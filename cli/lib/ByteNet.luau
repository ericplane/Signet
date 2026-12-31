--!strict
-- Records ByteNet definition calls for `signet convert --from bytenet`.

local Emit = require("./Emit")
local Model = require("./Model")
local Scan = require("./Scan")
local Zap = require("./Zap")

type Node = Model.Node

local ByteNet = {}

local TYPE = table.freeze({}) -- private key for the ByteNet type name

export type Packet = {
	Name: string?, -- namespace key if assigned
	Value: any,
	Reliability: any,
	Callback: any,
	Object: any,
	Order: number,
}

export type Namespace = { Name: string, Packets: { Packet }, Result: { [string]: any }, Order: number }

export type Recorder = { Namespaces: { Namespace }, Packets: { Packet } }

local function noop(): any
	return nil
end

--- Mirrors ByteNet 0.4.6 so a definition module can run with tagged tables for types
--- and recorded packets.
function ByteNet.Shim(): (any, Recorder)
	local recorder: Recorder = { Namespaces = {}, Packets = {} }
	local factories: { [any]: Packet } = {}
	local tokens: { [string]: any } = {}
	local function token(name: string): any
		local found = tokens[name]
		if found == nil then
			found = table.freeze({ [TYPE] = name })
			tokens[name] = found
		end
		return found
	end
	local shim: { [string]: any } = {}
	shim.definePacket = function(props: any): any
		if type(props) ~= "table" then
			error("Signet: ByteNet.definePacket(props) expects a table", 2)
		end
		local packet: Packet = {
			Name = nil,
			Value = props.value,
			Reliability = props.reliabilityType,
			Callback = props.callbackBehavior,
			Object = nil,
			Order = #recorder.Packets + 1,
		}
		local object = setmetatable({}, {
			__index = function(): any
				-- Listening, sending to any set of players and waiting do nothing here.
				return noop
			end,
		})
		packet.Object = object
		table.insert(recorder.Packets, packet)
		-- ByteNet's namespace calls the function returned by definePacket with the
		-- packet id.
		local factory = function(_id: any): any
			return object
		end
		factories[factory] = packet
		return factory
	end
	shim.defineNamespace = function(name: any, callback: any): any
		if type(name) ~= "string" or type(callback) ~= "function" then
			error("Signet: ByteNet.defineNamespace(name, function) expects a name and a function", 2)
		end
		local namespace: Namespace = { Name = name, Packets = {}, Result = {}, Order = #recorder.Namespaces + 1 }
		table.insert(recorder.Namespaces, namespace)
		local packets = (callback :: any)()
		if type(packets) ~= "table" then
			error(`Signet: the ByteNet namespace {name} returned no table of packets`, 2)
		end
		for key, factory in packets do
			local packet = factories[factory]
			if type(key) == "string" and packet then
				packet.Name = key
				table.insert(namespace.Packets, packet)
				namespace.Result[key] = factory(0)
			end
		end
		table.sort(namespace.Packets, function(a: Packet, b: Packet): boolean
			return a.Order < b.Order
		end)
		return namespace.Result
	end
	shim.array = function(item: any): any
		return table.freeze({ [TYPE] = "array", Item = item })
	end
	shim.optional = function(inner: any): any
		return table.freeze({ [TYPE] = "optional", Inner = inner })
	end
	shim.map = function(key: any, value: any): any
		return table.freeze({ [TYPE] = "map", Key = key, Value = value })
	end
	shim.struct = function(fields: any): any
		return table.freeze({ [TYPE] = "struct", Fields = fields })
	end
	for _, name in
		{
			"bool",
			"uint8",
			"uint16",
			"uint32",
			"int8",
			"int16",
			"int32",
			"float32",
			"float64",
			"cframe",
			"string",
			"vec2",
			"vec3",
			"buff",
			"inst",
			"unknown",
			"nothing",
		}
	do
		shim[name] = token(name)
	end
	-- An unknown name stays a token, so that Build can report it. ByteNet itself
	-- returns nil.
	setmetatable(shim, {
		__index = function(_, key: any): any
			return if type(key) == "string" then token(key) else nil
		end,
	})
	return shim, recorder
end

-- Accepts chained instance lookups, so that a game's require path leads to the
-- recording shim.
local function proxy(path: string): any
	return setmetatable({ __Path = path }, {
		__index = function(_, key: any): any
			return proxy(path .. "." .. tostring(key))
		end,
		__call = function(_, ...: any): any
			local first = select(1, ...)
			if type(first) == "table" and rawget(first, "__Path") ~= nil and select("#", ...) >= 2 then
				return proxy(path .. "." .. tostring(select(2, ...)))
			end
			return proxy(path .. "()")
		end,
	})
end

function ByteNet.Environment(shim: any, globals: { [string]: any }, library: string?): { [string]: any }
	local needle = library or "bytenet"
	local function shimRequire(target: any): any
		local name = if type(target) == "table" then rawget(target, "__Path") else tostring(target)
		if type(name) == "string" and string.find(string.lower(name), needle, 1, true) then
			return shim
		end
		return proxy(`require({name})`)
	end
	return setmetatable({
		require = shimRequire,
		game = proxy("game"),
		workspace = proxy("workspace"),
		script = proxy("script"),
		Enum = if globals.Enum == nil then proxy("Enum") else nil,
	}, { __index = globals }) :: any
end

local SCALARS: { [string]: string } = {
	uint8 = "U8",
	uint16 = "U16",
	uint32 = "U32",
	int8 = "I8",
	int16 = "I16",
	int32 = "I32",
	float32 = "F32",
	float64 = "F64",
	bool = "Bool",
	nothing = "None",
	vec2 = "Vector2",
	vec3 = "Vector3",
}

-- Where ByteNet has no bound, the conversion starts with Signet's Const.DefaultMax. The
-- choice is marked, so that Fit can lower it to meet a budget.
local BOUND: { [string]: number } = { String = 256, Buffer = 1024, Unknown = 1024, Array = 256, Map = 64 }

local function invented(kind: string, extra: { [string]: any }?): Node
	local node: any = { Kind = kind, MaxLength = BOUND[kind], Chosen = true }
	for key, value in extra or {} do
		node[key] = value
	end
	return node
end

-- An unreadable source type stays Unknown. Client sends need an explicit codec before
-- Signet will accept them.
local function unresolved(): Node
	local node: any = invented("Unknown")
	node.Unresolved = true
	return node
end

local function typeName(value: any): string?
	if type(value) == "table" then
		local name = rawget(value, TYPE)
		if type(name) == "string" then
			return name
		end
	end
	return nil
end

--- Converts one ByteNet type for Emit and appends report lines to `notes`.
function ByteNet.Type(value: any, notes: { string }): Node
	local name = typeName(value)
	if name == nil then
		local path = if type(value) == "table" then rawget(value, "__Path") else nil
		local what = if type(path) == "string"
			then `{path} comes from a module the converter does not follow`
			else `a {typeof(value)} value is not a ByteNet type`
		table.insert(
			notes,
			`{what}; it became t.Unknown({BOUND.Unknown}) without AllowUnknown, so Net.Define refuses it client-sent: write its t.* codec (the byte figures count it as 1 B).`
		)
		return unresolved()
	end
	local scalar = SCALARS[name]
	if scalar then
		return { Kind = scalar }
	elseif name == "string" then
		table.insert(
			notes,
			`string: ByteNet allows up to 65,535 B (a u16 length); t.String({BOUND.String}) (Signet's default) is written out: raise it if your values are longer.`
		)
		return invented("String")
	elseif name == "buff" then
		table.insert(
			notes,
			`buff: ByteNet allows up to 65,535 B (a u16 length); t.Buffer({BOUND.Buffer}) (Signet's default) is written out: raise it if your buffers are longer.`
		)
		return invented("Buffer")
	elseif name == "cframe" then
		table.insert(
			notes,
			'cframe: ByteNet sends an f32 position and f32 XYZ angles (24 B); Signet\'s default t.CFrame() quantizes rotation (13-19 B): use t.CFrame({ Rotation = "Exact" }) for exact values.'
		)
		return { Kind = "CFrame" }
	elseif name == "inst" then
		table.insert(notes, "inst became t.AnyInstance: name the class (t.Instance.BasePart) so Signet checks IsA.")
		return { Kind = "AnyInstance" }
	elseif name == "unknown" then
		table.insert(
			notes,
			`unknown became t.Unknown({BOUND.Unknown}): it carries nil, booleans, numbers, strings, buffers, Vector3 and tables of them, not Instances or other datatypes (ByteNet's unknown did), at most {BOUND.Unknown} B in the payload (ByteNet sent it through the remote's reference list: one index byte in its count); prefer a typed schema.`
		)
		return invented("Unknown")
	elseif name == "array" then
		table.insert(
			notes,
			`array: ByteNet counts with a u16 (up to 65,535 elements); t.Array(T, {BOUND.Array}) (Signet's default) is written out: raise it if you send more.`
		)
		local item = ByteNet.Type((value :: any).Item, notes)
		return invented("Array", { Item = item })
	elseif name == "map" then
		table.insert(
			notes,
			`map: ByteNet counts with a u16 (up to 65,535 entries); t.Map(K, V, {BOUND.Map}) (Signet's default) is written out: raise it if you send more.`
		)
		local key = ByteNet.Type((value :: any).Key, notes)
		return invented("Map", { Key = key, Value = ByteNet.Type((value :: any).Value, notes) })
	elseif name == "optional" then
		local inner = ByteNet.Type((value :: any).Inner, notes)
		if inner.Kind == "Optional" or inner.Kind == "None" then
			table.insert(
				notes,
				"optional(optional(T)) / optional(nothing) is redundant in Signet; it became the inner type."
			)
			return inner
		end
		return { Kind = "Optional", Inner = inner }
	elseif name == "struct" then
		local fields: { [string]: Node } = {}
		local order: { string } = {}
		local source = (value :: any).Fields
		for key, child in if type(source) == "table" then source else {} do
			if type(key) == "string" then
				fields[key] = ByteNet.Type(child, notes)
				table.insert(order, key)
			end
		end
		table.sort(order)
		return { Kind = "Struct", Fields = fields, FieldOrder = order }
	end
	table.insert(
		notes,
		`ByteNet.{name} is not a ByteNet 0.4.6 type (ByteNet reads it as nil); it became t.Unknown({BOUND.Unknown}) without AllowUnknown: replace it with a t.* codec.`
	)
	return unresolved()
end

local function bytes(node: Node, aliases: { [string]: Node }): number
	local kind = node.Kind
	if kind == "U8" or kind == "I8" or kind == "Bool" or kind == "AnyInstance" or kind == "Unknown" then
		return 1
	elseif kind == "U16" or kind == "I16" then
		return 2
	elseif kind == "U32" or kind == "I32" or kind == "F32" then
		return 4
	elseif kind == "F64" or kind == "Vector2" then
		return 8
	elseif kind == "Vector3" then
		return 12
	elseif kind == "CFrame" then
		return 24
	elseif kind == "None" then
		return 0
	elseif kind == "String" or kind == "Buffer" then
		return 2 + (node.MaxLength or 0)
	elseif kind == "Optional" then
		return 1 + bytes(node.Inner :: Node, aliases)
	elseif kind == "Array" then
		return 2 + (node.MaxLength or 0) * bytes(node.Item :: Node, aliases)
	elseif kind == "Map" then
		return 2 + (node.MaxLength or 0) * (bytes(node.Key :: Node, aliases) + bytes(node.Value :: Node, aliases))
	elseif kind == "Struct" then
		local total = 0
		for _, field in node.FieldOrder or {} do
			total += bytes((node.Fields :: any)[field], aliases)
		end
		return total
	end
	error(`Signet: no ByteNet byte cost for schema kind {kind}`, 0)
end

local function recordBytes(single: Node?, args: { Node }?, aliases: { [string]: Node }): number
	local total = 0
	for _, node in args or { single or { Kind = "None" } :: Node } do
		total += bytes(node, aliases)
	end
	return total
end

local function seen(sources: { string }, key: string, suffix: string): boolean
	local pattern = "%f[%w_]" .. Scan.Escape(key) .. suffix
	for _, source in sources do
		if string.find(Scan.StripComments(source), pattern) then
			return true
		end
	end
	return false
end

local function validName(name: string): string
	local fixed = string.gsub(name, "[^%w_]", "_")
	return if fixed == "" then "Unnamed" else fixed
end

export type Options = {
	Name: string, -- define name (the module's stem)
	Source: string, -- shown in the header
	Sources: { string }?, -- game sources scanned for each packet's direction
}

--- Builds a module from recorded packets and the definition module's return value.
function ByteNet.Build(recorder: Recorder, returned: any, options: Options): Emit.Module
	local sources = options.Sources or {}
	local moduleNotes: { string } = {}
	-- Where each namespace's packets go: to the top level or into a Signet namespace.
	local paths: { [Namespace]: { string } } = {}
	for _, namespace in recorder.Namespaces do
		if returned == namespace.Result then
			paths[namespace] = {}
		end
	end
	if type(returned) == "table" then
		for _, namespace in recorder.Namespaces do
			if paths[namespace] == nil then
				for key, value in returned do
					if value == namespace.Result and type(key) == "string" then
						paths[namespace] = { validName(key) }
						break
					end
				end
			end
		end
	end
	for _, namespace in recorder.Namespaces do
		if paths[namespace] == nil then
			paths[namespace] = { validName(namespace.Name) }
			table.insert(
				moduleNotes,
				`the module does not return the ByteNet namespace "{namespace.Name}", so its packets are under the Signet namespace {validName(
					namespace.Name
				)}.`
			)
		end
	end
	local members: { Emit.Member } = {}
	local scanned = false
	for _, namespace in recorder.Namespaces do
		for _, packet in namespace.Packets do
			local key = packet.Name :: string
			local notes: { string } = {}
			local payload = ByteNet.Type(packet.Value, notes)
			local delivery: "Reliable" | "Unreliable" = "Reliable"
			if packet.Reliability == "unreliable" then
				delivery = "Unreliable"
			elseif packet.Reliability ~= nil and packet.Reliability ~= "reliable" then
				table.insert(
					notes,
					`reliabilityType {tostring(packet.Reliability)} is not "reliable" or "unreliable"; it became Reliable.`
				)
			end
			if packet.Callback ~= nil then
				table.insert(
					notes,
					"callbackBehavior has no equivalent: Signet runs each handler on its own reusable thread and every On adds a listener."
				)
			end
			local toServer = seen(sources, key, "%.send%s*%(")
			local toClient = seen(sources, key, "%.sendTo%a*%s*%(")
			local kind: Model.MemberKind
			if toServer and not toClient then
				kind = "ToServer"
				scanned = true
			elseif toClient and not toServer then
				kind = "ToClient"
				scanned = true
			else
				kind = "Duplex"
				table.insert(
					notes,
					if toServer
						then "sent from both realms, so it became a Duplex; split it into ToServer + ToClient if each direction carries different data."
						else "no .send( / .sendTo...( call was found in the scanned sources; it became a Duplex. Pick ToServer or ToClient."
				)
			end
			table.insert(
				members,
				{
					Name = key,
					Namespace = table.clone(paths[namespace]),
					Kind = kind,
					Delivery = delivery,
					Tuple = false,
					Args = nil,
					ArgNames = nil,
					Payload = payload,
					Response = nil,
					RateLimit = nil,
					Notes = Zap.Unique(notes),
				} :: Emit.Member
			)
		end
	end
	local loose = 0
	for _, packet in recorder.Packets do
		if packet.Name == nil then
			loose += 1
		end
	end
	if loose > 0 then
		table.insert(
			moduleNotes,
			`{loose} definePacket call(s) were never placed in a namespace (ByteNet only sends a namespace's packets); they were not converted.`
		)
	end
	if #members == 0 then
		table.insert(moduleNotes, "the module defined no packets; nothing was converted.")
	end
	if scanned then
		table.insert(
			moduleNotes,
			"ByteNet packets go both ways; each definition's direction comes from the scanned game sources (.send( -> ToServer, .sendTo...( -> ToClient)."
		)
	end
	table.insert(
		moduleNotes,
		"call sites: send(v) -> Fire(v); sendTo(v, player) -> Fire(player, v); sendToAll(v) -> FireAll(v); sendToList(v, players) -> FireList(players, v); sendToAllExcept(v, player) -> FireExcept(player, v); listen(function(data, player)) -> On(function(player, data)) on the server (the player comes first)."
	)
	-- When the module returns a namespace, the define takes that namespace's name.
	local name = options.Name
	for _, namespace in recorder.Namespaces do
		if returned == namespace.Result then
			name = validName(namespace.Name)
		end
	end
	local module: Emit.Module = {
		Name = name,
		Source = options.Source,
		From = "bytenet",
		Aliases = {},
		Members = members,
		Notes = moduleNotes,
	}
	Zap.FitSolverBudget(module)
	Zap.AddByteCosts(module, "ByteNet", recordBytes)
	return module
end

--- Runs the output of cli/lib/Prepass with the ByteNet shim and converts the recorded
--- definitions.
function ByteNet.Convert(
	source: string,
	compile: (string, { [string]: any }) -> () -> any,
	globals: { [string]: any },
	options: Options
): Emit.Module
	local shim, recorder = ByteNet.Shim()
	local chunk = compile(source, ByteNet.Environment(shim, globals))
	local ok, returned = pcall(chunk)
	if not ok then
		error(`Signet: running {options.Source} with the ByteNet recording shim failed: {returned}`, 0)
	end
	return ByteNet.Build(recorder, returned, options)
end

return ByteNet
