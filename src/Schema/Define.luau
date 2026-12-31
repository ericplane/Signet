--!optimize 1
--!strict
-- Builds immutable definitions and shares matching schemas across runtimes.

local Shapes = require(script.Parent.Parent.Core.Shapes)
local Const = require(script.Parent.Parent.Core.Const)
local Env = require(script.Parent.Parent.Core.Env)
local Raise = require(script.Parent.Parent.Core.Raise)
local Node = require(script.Parent.Node)
local Compile = require(script.Parent.Compile)
local Canon = require(script.Parent.Canon)
local Options = require(script.Parent.Options)
local Validate = require(script.Parent.Parent.Codec.Validate)
local Zero = require(script.Parent.Parent.Codec.Zero)
local Log = require(script.Parent.Parent.Features.Log)

type DefineRecord = Shapes.DefineRecord
type DefinitionSpec = Shapes.DefinitionSpec
type MemberRecord = Shapes.MemberRecord
type Entry = { Path: string, Name: string, Spec: DefinitionSpec }

local Define = {}

local CONSTRUCTOR: { [string]: string } = {
	ToServer = "Net.ToServer",
	ToClient = "Net.ToClient",
	Duplex = "Net.Duplex",
	Call = "Net.Call",
	CallClient = "Net.CallClient",
	Value = "Net.Value",
}
local CURRIED: { [string]: string } = {
	ToServer = "Net.ToServerArgs",
	ToClient = "Net.ToClientArgs",
	Call = "Net.CallArgs",
}
local EVERYONE_SERVICES: { [string]: boolean } = {
	ReplicatedStorage = true,
	ReplicatedFirst = true,
	Workspace = true,
	StarterPlayer = true,
	StarterGui = true,
	StarterPack = true,
}
local GRANTED_SERVICES: { [string]: boolean } = { ServerStorage = true, ServerScriptService = true }
local TUPLE_UNITS = 4 -- solver cost per tuple in struct units

local specs: { [any]: boolean } = setmetatable({}, { __mode = "k" }) :: any
local bundles: { [any]: DefineRecord } = setmetatable({}, { __mode = "k" }) :: any
local records: { DefineRecord } = {}
local byName: { [string]: DefineRecord } = {}
local listeners: { (record: DefineRecord) -> () } = {}
local serial = 0
local sizeTable = false

local describe = Raise.Describe

-- Roblox refuses require during an Actor's parallel phase. Keep modules loaded in the
-- serial phase so the Actor can index the define again in parallel.
local api: any, faces: any
local function lazyApi(): any
	api = api or (require :: any)(script.Parent.Parent.Api)
	return api
end

local function lazyFaces(): any
	faces = faces or (require :: any)(script.Parent.Faces)
	return faces
end

local function isNetTable(value: any): boolean
	return type(value) == "table"
		and type(rawget(value, "Define")) == "function"
		and type(rawget(value, "ToServer")) == "function"
end

function Define.Spec(kind: Shapes.MemberKind, a: any, b: any?, options: any?): DefinitionSpec
	local constructor = CONSTRUCTOR[kind]
	if constructor == nil then
		error(`Signet: unknown definition kind {describe(kind)}`, 2)
	end
	if isNetTable(a) then
		Raise.User(`Signet: {constructor} is called with ':'; call it with '.' not ':'`)
	end
	if options ~= nil and type(options) ~= "table" then
		error(`Signet: {constructor}: options must be a table, got {describe(options)}`, 3)
	end
	local isCall = kind == "Call" or kind == "CallClient"
	local spec: DefinitionSpec = {
		Kind = kind,
		Payload = if isCall then nil else a,
		Request = if isCall then a else nil,
		Response = if isCall then b else nil,
		Args = nil,
		Tuple = false,
		Options = options,
	}
	-- The cast keeps the solver from narrowing spec to read-only fields.
	table.freeze(spec :: any)
	specs[spec] = true
	return spec
end

--- Curried events take one codec per argument in the signature. Calls take the response
--- codec first, then the argument codecs.
function Define.Curried(kind: Shapes.MemberKind, signature: any, options: any?): (...any) -> DefinitionSpec
	local constructor = CURRIED[kind]
	if constructor == nil then
		error(`Signet: {describe(kind)} has no tuple form (Net.ToServerArgs, Net.ToClientArgs, Net.CallArgs)`, 2)
	end
	if isNetTable(signature) then
		Raise.User(`Signet: {constructor} is called with ':'; call it with '.' not ':'`)
	end
	if type(signature) ~= "function" then
		error(
			`Signet: {constructor}: the first argument is the signature, an annotated function literal such as function(position: Vector3, speed: number) end; got {describe(
				signature
			)}`,
			3
		)
	end
	if options ~= nil and type(options) ~= "table" then
		error(`Signet: {constructor}: options must be a table, got {describe(options)}`, 3)
	end
	local arity, variadic = debug.info(signature :: (...any) -> ...any, "a")
	if variadic then
		error(`Signet: {constructor}: the signature must not be variadic (...); name each parameter`, 3)
	end
	local isCall = kind == "Call"
	local max = if isCall then Const.Wire.MaxCallArgs else Const.Wire.MaxArgs
	if arity > max then
		error(`Signet: {constructor}: the signature has {arity} parameters; the tuple form takes at most {max}`, 3)
	end
	return function(...: any): DefinitionSpec
		local count = select("#", ...)
		local first = if isCall then 2 else 1
		local given = count - first + 1
		if isCall and (count == 0 or (...) == nil) then
			error(
				`Signet: {constructor}(...): pass the response codec first, then one codec per signature parameter`,
				2
			)
		end
		if given ~= arity then
			error(
				`Signet: {constructor}(...): the signature has {arity} parameter(s) but {math.max(given, 0)} codec(s) were given`,
				2
			)
		end
		local args = table.create(arity)
		for i = first, count do
			local codec = select(i, ...)
			if codec == nil then
				error(`Signet: {constructor}(...): the codec for parameter {i - first + 1} is nil`, 2)
			end
			table.insert(args, codec)
		end
		table.freeze(args)
		local spec: DefinitionSpec = {
			Kind = kind,
			Payload = nil,
			Request = nil,
			Response = if isCall then (...) else nil,
			Args = args,
			Tuple = true,
			Options = options,
		}
		table.freeze(spec :: any)
		specs[spec] = true
		return spec
	end
end

function Define.Record(bundle: any): DefineRecord?
	return bundles[bundle]
end

function Define.All(): { DefineRecord }
	return table.clone(records)
end

function Define.OnDefine(callback: (record: DefineRecord) -> ()): Shapes.Disconnect
	table.insert(listeners, callback)
	return function()
		local index = table.find(listeners, callback)
		if index ~= nil then
			table.remove(listeners, index)
		end
	end
end

-- Define location and diagnostics ---------------------------------------------
function Define.ChunkPath(chunkName: string?): string?
	if type(chunkName) ~= "string" then
		return nil
	end
	local inner = string.match(chunkName, '^%[string "(.*)"%]$')
	if inner ~= nil then
		return inner
	end
	return string.match(chunkName, "^[@=]?(.*)$")
end

--- Classifies the first path component. For an unknown service, the caller defaults to
--- Everyone and warns in Studio.
function Define.Classify(chunkName: string?): "Everyone" | "Granted" | "Unknown"
	local path = Define.ChunkPath(chunkName)
	if path == nil then
		return "Unknown"
	end

	local service = string.match(path, "^([^%.]+)")
	if service == nil then
		return "Unknown"
	elseif EVERYONE_SERVICES[service] then
		return "Everyone"
	elseif GRANTED_SERVICES[service] then
		return "Granted"
	end
	return "Unknown"
end

local function primaryCodec(member: MemberRecord): Shapes.CompiledCodec?
	return member.Payload.S2C or member.Payload.C2S or member.Request.C2S or member.Request.S2C
end

local function printSizeTable(record: DefineRecord)
	local lines = { `Signet: size table for {record.Name} ({record.HashHex}, {record.Units} solver units)` }
	for _, member in record.Members do
		local codec = primaryCodec(member)
		local size = if codec ~= nil then codec.Size else nil
		local bytes = if size == nil
			then "?"
			elseif size.MaxSize == size.MinSize then `{size.MinSize} B fixed`
			else `{size.MinSize}..{if size.MaxSize ~= nil then tostring(size.MaxSize) else "?"} B`
		local idBytes = if member.Options.Hot then "1" else "1-2"
		table.insert(lines, `  {member.Path}  {member.Kind}  {bytes}  id {idBytes} B`)
	end
	print(table.concat(lines, "\n"))
end

function Define.SetSizeTable(enabled: boolean): ()
	local was = sizeTable
	sizeTable = enabled == true
	if sizeTable and not was and Env.IsStudio() then
		for _, record in records do
			printSizeTable(record)
		end
	end
end

--- Test teardown clears records but keeps runtime states and listeners. Net.Stop never
--- calls this.
function Define.Reset(): ()
	table.clear(records)
	table.clear(byName)
	sizeTable = false
end

-- A table with a metatable belongs to the game, as with t.Wrap. Leave it unfrozen and
-- share it with the copy.
local function deepFreeze(value: any, seen: { [any]: boolean }): any
	if type(value) ~= "table" or seen[value] or getmetatable(value) ~= nil then
		return value
	end
	seen[value] = true
	for key, item in value do
		deepFreeze(key, seen)
		deepFreeze(item, seen)
	end
	if not table.isfrozen(value) then
		table.freeze(value)
	end
	return value
end

-- Copy defaults before freezing them so caller-owned tables stay writable.
local function deepCopy(value: any, seen: { [any]: any }): any
	if seen[value] ~= nil then
		return seen[value]
	elseif type(value) == "buffer" then
		local bytes = buffer.create(buffer.len(value))
		buffer.copy(bytes, 0, value)
		seen[value] = bytes
		return bytes
	elseif type(value) ~= "table" or getmetatable(value) ~= nil then
		return value
	end
	local out = {}
	seen[value] = out
	for key, item in value do
		out[deepCopy(key, seen)] = deepCopy(item, seen)
	end
	return out
end

-- Collecting members ----------------------------------------------------------
local function collect(
	name: string,
	defs: { [any]: any },
	tree: { [string]: any },
	prefix: string,
	depth: number,
	out: { Entry }
)
	local keys: { string } = {}
	for key in defs do
		if type(key) ~= "string" then
			local where = if prefix == "" then name else `{name}.{prefix}`
			error(`Signet: {where}: definition names must be strings, got {describe(key)}`, 0)
		end
		table.insert(keys, key)
	end
	table.sort(keys)
	for _, key in keys do
		local path = if prefix == "" then key else `{prefix}.{key}`
		if key == "" or string.find(key, ".", 1, true) ~= nil then
			error(`Signet: {name}: definition name {describe(key)} must be non-empty and contain no '.'`, 0)
		elseif string.sub(key, 1, 2) == "__" then
			error(`Signet: {name}.{path}: names starting with '__' are reserved`, 0)
		end
		local value = defs[key]
		if specs[value] then
			table.insert(out, { Path = path, Name = key, Spec = value })
			tree[key] = path -- replaced by the MemberRecord once it is built
		elseif Node.IsNode(value) then
			error(`Signet: {name}.{path}: '{key}' is a codec, not a definition; wrap it, e.g. Net.ToServer(...)`, 0)
		elseif type(value) == "table" then
			if depth >= Const.Wire.NamespaceDepth then
				error(`Signet: {name}.{path}: namespaces nest at most {Const.Wire.NamespaceDepth} levels`, 0)
			end
			local subtree = {}
			tree[key] = subtree
			collect(name, value, subtree, path, depth + 1, out)
		else
			error(
				`Signet: {name}.{path}: '{key}' is not a definition (got {typeof(value)}); use Net.ToServer, Net.ToClient, Net.Duplex, Net.Call, Net.CallClient or Net.Value`,
				0
			)
		end
	end
end

local function warn(code: string, message: string)
	Log.Emit(nil, code :: any, "Warn", message)
end

local function payloadArity(node: Shapes.SchemaNode?, args: { Shapes.SchemaNode }?): number
	if args ~= nil then
		return #args
	end
	return if node ~= nil and node.Kind == "None" then 0 else 1
end

local function compile(
	direction: Shapes.Direction,
	node: Shapes.SchemaNode?,
	args: { Shapes.SchemaNode }?,
	fullName: string,
	options: Shapes.NormalizedOptions,
	studio: boolean
): Shapes.CompiledCodec
	local compileOptions: Shapes.CompileOptions = {
		Direction = direction,
		Path = fullName,
		AllowUnknown = options.AllowUnknown,
		AllowCustom = options.AllowCustom,
		Studio = studio,
		Warn = warn,
	}
	if args ~= nil then
		return Compile.Args(args, compileOptions)
	end
	return Compile.Payload(node :: Shapes.SchemaNode, compileOptions)
end

local NO_CODECS = table.freeze({})

local function buildMember(
	record: any,
	entry: Entry,
	studio: boolean,
	checkOptions: { Studio: boolean, Warn: (code: string, message: string) -> () }
): MemberRecord
	local spec = entry.Spec
	local kind = spec.Kind
	local fullName = `{record.Name}.{entry.Path}`
	local isCall = kind == "Call" or kind == "CallClient"

	local schema: Shapes.SchemaNode?, args: { Shapes.SchemaNode }? = nil, nil
	local request: Shapes.SchemaNode?, response: Shapes.SchemaNode? = nil, nil
	if spec.Tuple then
		local normalized: { Shapes.SchemaNode } = {}
		for i, codec in spec.Args :: { any } do
			normalized[i] = Node.Normalize(codec, `{fullName} argument {i}`)
		end
		args = table.freeze(normalized)
		if isCall then
			response = Node.Normalize(spec.Response, `{fullName} response`)
		end
	elseif isCall then
		request = Node.Normalize(spec.Request, `{fullName} request`)
		response = Node.Normalize(spec.Response, `{fullName} response`)
	else
		schema = Node.Normalize(spec.Payload, fullName)
	end

	local member: any = {
		Define = record,
		Name = entry.Name,
		Path = entry.Path,
		FullName = fullName,
		Kind = kind,
		Tuple = spec.Tuple,
		Arity = payloadArity(schema or request, args),
		C2S = kind == "ToServer" or kind == "Duplex" or kind == "Call",
		S2C = kind == "ToClient" or kind == "Duplex" or kind == "CallClient" or kind == "Value",
		C2SIndex = nil,
		S2CIndex = nil,
		Options = nil,
		Schema = schema,
		Args = args,
		RequestSchema = request,
		ResponseSchema = response,
		Payload = if isCall then NO_CODECS else {},
		Request = if isCall then {} else NO_CODECS,
		Response = if isCall then {} else NO_CODECS,
		Default = nil,
		Delta = nil,
		Hash0 = 0,
		Hash1 = 0,
		Label = `Signet:on:{fullName}`,
	}

	local options: Shapes.NormalizedOptions
	local default: any, hasDefault = nil, false
	if isCall then
		options = Options.Call(spec.Options, kind, member, fullName)
	elseif kind == "Value" then
		options, default, hasDefault = Options.Value(spec.Options, fullName)
	else
		options = Options.Event(spec.Options, kind, member, fullName)
	end
	member.Options = options

	if isCall then
		local requestDirection: Shapes.Direction = if kind == "Call" then "C2S" else "S2C"
		local responseDirection: Shapes.Direction = if kind == "Call" then "S2C" else "C2S"
		member.Request[requestDirection] =
			compile(requestDirection, member.RequestSchema, member.Args, fullName, options, studio)
		member.Response[responseDirection] =
			compile(responseDirection, member.ResponseSchema, nil, fullName, options, studio)
	else
		if member.C2S then
			member.Payload.C2S = compile("C2S", member.Schema, member.Args, fullName, options, studio)
		end
		if member.S2C then
			member.Payload.S2C = compile("S2C", member.Schema, member.Args, fullName, options, studio)
		end
	end

	if kind == "Value" then
		local node = member.Schema :: Shapes.SchemaNode
		if hasDefault then
			local problem = Validate.Default(node, default, "default")
				or (if studio then Validate.Misnamed(node, default, "default") else nil)
			if problem ~= nil then
				error(`Signet: {fullName}: {problem}`, 0)
			end
			member.Default = deepFreeze(deepCopy(default, {}), {})
		else
			local ok, zero = Zero.Of(node)
			if not ok then
				error(
					`Signet: {fullName}: Net.Value needs a Default ({Node.Describe(node)} has no zero value) or t.Optional(...)`,
					0
				)
			end
			member.Default = deepFreeze(zero, {})
		end
		if options.Delta then
			-- Only delta values need a field plan. Building it leaves the native
			-- encoder unloaded.
			member.Delta = (require :: any)(script.Parent.Parent.Codec.DeltaPlan).Plan(node, fullName)
		end
	end

	Compile.CheckMember(member, checkOptions)
	member.Hash0, member.Hash1 = Canon.MemberHash(member)

	if isCall then
		table.freeze(member.Request)
		table.freeze(member.Response)
	else
		table.freeze(member.Payload)
	end
	return member :: MemberRecord -- frozen after Define.Define sets the canonical indices
end

-- Canonical order -------------------------------------------------------------
local function canonicalLess(a: MemberRecord, b: MemberRecord): boolean
	if a.Options.Hot ~= b.Options.Hot then
		return a.Options.Hot
	end
	return a.Path < b.Path
end

local function pathLess(a: Entry, b: Entry): boolean
	return a.Path < b.Path
end

-- Canonical member order puts Hot members first, then sorts by path.
local function canonicalOrder(members: { MemberRecord }, direction: "C2S" | "S2C"): ({ MemberRecord }, number)
	local list: { MemberRecord } = {}
	for _, member in members do
		if (member :: any)[direction] then
			table.insert(list, member)
		end
	end
	table.sort(list, canonicalLess)
	local hot = 0
	for index, member in list do
		local writable: any = member
		if direction == "C2S" then
			writable.C2SIndex = index
		else
			writable.S2CIndex = index
		end
		if member.Options.Hot then
			hot += 1
		end
	end
	return table.freeze(list), hot
end

local function finishTree(tree: { [string]: any }, byPath: { [string]: MemberRecord })
	for key, value in tree do
		if type(value) == "string" then
			tree[key] = byPath[value]
		else
			finishTree(value, byPath)
		end
	end
	table.freeze(tree)
end

-- Roblox inlines this helper into __index, so Raise.User finds the caller without
-- counting stack levels.
local function bundleError(record: DefineRecord, key: any): never
	return Raise.User(
		`Signet: '{record.Name}' has no field '{tostring(key)}'; use require(...).Server or require(...).Client`
	)
end

local BundleMeta = {}

function BundleMeta.__index(self: any, key: any): any
	local record = bundles[self]
	if key ~= "Server" and key ~= "Client" then
		bundleError(record, key)
	end
	if Env.IsRunning() then
		local realm = Env.Realm()
		if realm ~= nil and realm ~= key then
			local other = if key == "Server" then "Client" else "Server"
			local use = `Use require(...).{other} here`
			if Env.Sims > 0 then
				use ..= `, or the {string.lower(key)} of your test's sim: {if key == "Client"
					then "sim.As(player)"
					else "sim.Server"}`
			end
			error(
				`Signet: '{record.Name}.{key}' is {string.lower(key)}-only, but this code runs on the {string.lower(
					realm
				)}. {use}.`,
				2
			)
		end
	end
	if Env.InActor() then
		-- An Actor must resolve the definition before entering its parallel phase.
		local ok, built = pcall(function()
			return lazyFaces().Build(lazyApi().Default(), record, key)
		end)
		if ok then
			return built
		elseif type(built) == "string" and string.find(built, "parallel phase", 1, true) then
			error(
				`Signet: '{record.Name}.{key}' was first indexed in an Actor's parallel phase, where Roblox refuses require. Index it once in the serial phase (the top of the Actor's script); its sends may then run in parallel.`,
				2
			)
		end
		error(built, 0)
	end
	return lazyFaces().Build(lazyApi().Default(), record, key)
end

function BundleMeta.__newindex(self: any)
	error(`Signet: '{bundles[self].Name}' is read-only`, 2)
end

function BundleMeta.__tostring(self: any): string
	return `Signet.Bundle({bundles[self].Name})`
end

-- Registration ----------------------------------------------------------------
function Define.Define(name: string, defs: any, options: any?, chunkName: string?): any
	if
		type(name) ~= "string"
		or name == ""
		or string.find(name, ".", 1, true) ~= nil
		or string.sub(name, 1, 2) == "__"
	then
		if type(name) == "table" and type(defs) == "string" then
			error("Signet: Net.Define is called with ':'; call it with '.' not ':'", 0)
		end
		error(
			`Signet: Net.Define: the define name must be a non-empty string without '.' (and not starting with '__'), got {describe(
				name
			)}`,
			0
		)
	end
	if type(defs) ~= "table" or specs[defs] or Node.IsNode(defs) then
		error(
			`Signet: {name}: Net.Define expects a table of definitions, e.g. \{ Hit = Net.ToServer(...) }, got {describe(
				defs
			)}`,
			0
		)
	end
	local defineOptions = Options.Define(options, name)

	chunkName = Define.ChunkPath(chunkName)
	local existing = byName[name]
	if existing ~= nil and existing.ModuleName ~= chunkName then
		error(
			`Signet: the define '{name}' exists twice: in {existing.ModuleName or "an unknown module"} and in {chunkName or "an unknown module"}. Define names must be unique in a game; rename one.`,
			0
		)
	end

	local entries: { Entry } = {}
	local tree: { [string]: any } = {}
	collect(name, defs, tree, "", 0, entries)
	table.sort(entries, pathLess)

	local studio = Env.IsStudio()
	local checkOptions = { Studio = studio, Warn = warn }

	local record: any = {
		Name = name,
		Serial = 0,
		Members = nil,
		ByPath = nil,
		C2S = nil,
		S2C = nil,
		HotC2S = 0,
		HotS2C = 0,
		Tree = nil,
		Hash0 = 0,
		Hash1 = 0,
		HashHex = nil,
		NameHash0 = 0,
		NameHash1 = 0,
		Audience = nil,
		AudienceSource = nil,
		Lazy = false,
		ModuleName = nil,
		Units = 0,
	}
	local members: { MemberRecord } = {}
	local byPath: { [string]: MemberRecord } = {}
	local units = 0
	for _, entry in entries do
		local member = buildMember(record, entry, studio, checkOptions)
		table.insert(members, member)
		byPath[member.Path] = member
		units += if member.Tuple then TUPLE_UNITS else 1
	end
	finishTree(tree, byPath)

	local c2s, hotC2S = canonicalOrder(members, "C2S")
	local s2c, hotS2C = canonicalOrder(members, "S2C")
	for _, member in members do
		table.freeze(member)
	end
	local hash0, hash1 = Canon.DefineHash(name, members)
	local nameHash0, nameHash1 = Canon.HashString(name)

	local audience: "Everyone" | "Granted"
	if defineOptions.Audience ~= nil then
		audience = defineOptions.Audience
	else
		local classified = Define.Classify(chunkName)
		if classified == "Unknown" then
			audience = "Everyone"
			if studio then
				warn(
					"DEFINE_AUDIENCE_UNKNOWN",
					`Signet: {name}: cannot tell where this define lives ({chunkName or "unknown module"}), so every player can see it. Set \{ Audience = "Everyone" } or \{ Audience = "Granted" } in Net.Define's options.`
				)
			end
		else
			audience = classified
		end
	end

	record.Members = table.freeze(members)
	record.ByPath = table.freeze(byPath)
	record.C2S = c2s
	record.S2C = s2c
	record.HotC2S = hotC2S
	record.HotS2C = hotS2C
	record.Tree = tree
	record.Hash0 = hash0
	record.Hash1 = hash1
	record.HashHex = Canon.Hex(hash0, hash1)
	record.NameHash0 = nameHash0
	record.NameHash1 = nameHash1
	record.Audience = audience

	record.Lazy = defineOptions.Lazy
	record.ModuleName = chunkName
	record.Units = units

	if studio then
		if units > Const.Wire.BudgetUnits then
			warn(
				"DEFINE_BUDGET",
				`Signet: {name} has {units} definition units (structs + 4 x tuples); Luau's type checker silently gives up past ~250 (sooner with tuples). Split this module by feature.`
			)
		end
		local types = defineOptions.Types
		if types ~= nil and types.DefineHash ~= record.HashHex then
			warn(
				"TYPES_STALE",
				`Signet: {name}: the generated types are stale (they were generated for {types.DefineHash}, the define is now {record.HashHex}); run signet types --luau.`
			)
		end
	end

	serial += 1
	record.Serial = serial
	table.freeze(record)
	local frozen = record :: DefineRecord

	local index = if existing ~= nil then table.find(records, existing) else nil
	if index ~= nil then
		records[index] = frozen
	else
		table.insert(records, frozen)
	end
	byName[name] = frozen
	if sizeTable and studio then
		printSizeTable(frozen)
	end

	-- Run every listener even after a failure, then rethrow the first error.
	local failure: any = nil
	for _, listener in table.clone(listeners) do
		local ok, err = pcall(listener, frozen)
		if not ok and failure == nil then
			failure = err
		end
	end
	if failure ~= nil then
		error(failure, 0)
	end

	local bundle = setmetatable({}, BundleMeta)
	bundles[bundle] = frozen
	return table.freeze(bundle)
end

return Define
