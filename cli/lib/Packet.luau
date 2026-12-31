--!strict
-- Records Packet definition calls for `signet convert --from packet`.

local Emit = require("./Emit")
local Model = require("./Model")
local Scan = require("./Scan")

type Node = Model.Node

local Packet = {}

-- Net.Define refuses timeouts above Core/Defaults.CallOptions.TimeoutMax in seconds.
Packet.TimeoutMax = 60

export type Recording = {
	Name: string,
	Types: { any }, -- type tokens / tables, as passed
	Response: { any }?, -- :Response(...) types
	Object: any, -- the packet object handed back to the module
	Order: number,
}

export type Recorder = { Packets: { Recording } }

local TOKEN = table.freeze({}) -- private key marking a type token

--- Returns the shim and its recorder. `shim(name, ...)` records a packet and
--- `shim.<TypeName>` returns a type token.
function Packet.Shim(): (any, Recorder)
	local recorder: Recorder = { Packets = {} }
	local tokens: { [string]: any } = {}
	local function noop(): any
		return nil
	end
	local signal = table.freeze({
		Connect = function()
			return table.freeze({ Disconnect = noop })
		end,
		Once = function()
			return table.freeze({ Disconnect = noop })
		end,
		Wait = noop,
	})
	local shim = setmetatable({}, {
		__index = function(_, key: any): any
			if type(key) ~= "string" then
				return nil
			end
			local token = tokens[key]
			if token == nil then
				token = table.freeze({ [TOKEN] = key })
				tokens[key] = token
			end
			return token
		end,
		__call = function(_, name: any, ...: any): any
			if type(name) ~= "string" then
				error("Signet: Packet(name, ...) expects a string name", 2)
			end
			local recording: Recording = {
				Name = name,
				Types = { ... },
				Response = nil,
				Object = nil,
				Order = #recorder.Packets + 1,
			}
			local object = setmetatable({}, {
				__index = function(_self: any, key: any): any
					if key == "Response" then
						return function(packet: any, ...: any): any
							recording.Response = { ... }
							return packet
						end
					elseif key == "OnServerEvent" or key == "OnClientEvent" then
						return signal
					end
					return noop
				end,
			})
			recording.Object = object
			table.insert(recorder.Packets, recording)
			return object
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
				-- A method call such as game:GetService("X") or x:WaitForChild("Y")
				-- passes the name second.
				local name = select(2, ...)
				return proxy(path .. "." .. tostring(name))
			end
			return proxy(path .. "()")
		end,
	})
end

function Packet.Environment(shim: any, globals: { [string]: any }): { [string]: any }
	local function shimRequire(target: any): any
		local name = if type(target) == "table" then rawget(target, "__Path") else tostring(target)
		if type(name) == "string" and string.find(string.lower(name), "packet", 1, true) then
			return shim
		end
		return proxy(`require({name})`)
	end
	return setmetatable({
		require = shimRequire,
		game = proxy("game"),
		workspace = proxy("workspace"),
		script = proxy("script"),
	}, { __index = globals }) :: any
end

local INTS: { [string]: string } = {
	NumberS8 = "I8",
	NumberS16 = "I16",
	NumberS24 = "I24",
	NumberS32 = "I32",
	NumberU8 = "U8",
	NumberU16 = "U16",
	NumberU24 = "U24",
	NumberU32 = "U32",
	NumberF16 = "F16",
	NumberF24 = "F24",
	NumberF32 = "F32",
	NumberF64 = "F64",
}

-- Codec/Generic limits t.Unknown to nil, booleans, numbers, strings, buffers, Vector3
-- and tables of those values.
local UNKNOWN_SCOPE =
	"Signet's t.Unknown carries nil, booleans, numbers, strings, buffers, Vector3 and tables of them, not Instances or other datatypes"

-- A Packet Static value indexes the module's own list of constants.
local STATIC: { [string]: true } = { Static1 = true, Static2 = true, Static3 = true }

local function tokenName(value: any): string?
	if type(value) == "table" then
		local name = rawget(value, TOKEN)
		if type(name) == "string" then
			return name
		end
	end
	return nil
end

local function convertToken(name: string, notes: { string }): Node
	local int = INTS[name]
	if int then
		return { Kind = int }
	elseif name == "String" then
		return { Kind = "String", MaxLength = 255 }
	elseif name == "StringLong" then
		table.insert(
			notes,
			'StringLong (up to 65,535 B) became t.String(16384): client-sent records above 16 KB need RateLimit = "Upload"; raise it deliberately.'
		)
		return { Kind = "String", MaxLength = 16384, Chosen = true }
	elseif name == "Characters" then
		table.insert(
			notes,
			"Characters became t.String(255, { Compact = true }): six bits for letters, digits, spaces and underscores (Packet's set has a dot, no underscore); text with any other character arrives too, unpacked."
		)
		return { Kind = "String", MaxLength = 255, Compact = true }
	elseif name == "Buffer" then
		return { Kind = "Buffer", MaxLength = 255 }
	elseif name == "BufferLong" then
		table.insert(
			notes,
			'BufferLong (up to 65,535 B) became t.Buffer(16384): client-sent records above 16 KB need RateLimit = "Upload"; raise it deliberately.'
		)
		return { Kind = "Buffer", MaxLength = 16384, Chosen = true }
	elseif name == "Boolean8" then
		return { Kind = "Bool" }
	elseif name == "Boolean1" then
		-- Packet packs a list of eight booleans into one byte.
		return { Kind = "Array", Item = { Kind = "Bool" }, MaxLength = 8 }
	elseif name == "NumberU4" then
		-- Packet packs a pair of four-bit numbers into one byte.
		return { Kind = "Array", Item = { Kind = "Int", Min = 0, Max = 15 }, MaxLength = 2 }
	elseif name == "BooleanNumber" then
		return {
			Kind = "Struct",
			Fields = { Boolean = { Kind = "Bool" }, Number = { Kind = "Int", Min = 0, Max = 127 } },
			FieldOrder = { "Boolean", "Number" },
		}
	elseif name == "Instance" then
		table.insert(notes, "Instance became t.AnyInstance: name the class (t.Instance.BasePart) so Signet checks IsA.")
		return { Kind = "AnyInstance" }
	elseif name == "Vector2S16" then
		return { Kind = "Vector2", Component = { Kind = "I16" } }
	elseif name == "Vector2F24" then
		return { Kind = "Vector2", Component = { Kind = "F24" } }
	elseif name == "Vector2F32" then
		return { Kind = "Vector2" }
	elseif name == "Vector3S16" then
		return { Kind = "Vector3", Component = { Kind = "I16" } }
	elseif name == "Vector3F24" then
		return { Kind = "Vector3", Component = { Kind = "F24" } }
	elseif name == "Vector3F32" then
		return { Kind = "Vector3" }
	elseif name == "CFrameF24U8" then
		return { Kind = "CFrame", Rotation = "Quat", Bits = 10, Position = { Kind = "F24" } }
	elseif name == "CFrameF32U8" then
		return { Kind = "CFrame", Rotation = "Quat", Bits = 10 }
	elseif name == "CFrameF32U16" then
		return { Kind = "CFrame", Rotation = "Quat" }
	elseif name == "Color3" or name == "BrickColor" or name == "UDim" or name == "UDim2" or name == "NumberRange" then
		return { Kind = name }
	elseif name == "Rect" then
		return Emit.Datatypes.Rect
	elseif name == "NumberSequence" or name == "ColorSequence" then
		table.insert(notes, `{name} became t.{name}(20): Signet bounds keypoints (20 is Roblox's own maximum).`)
		return { Kind = name, MaxLength = 20 }
	elseif name == "Nil" then
		return { Kind = "None" }
	elseif name == "Any" then
		table.insert(notes, `Any became t.Unknown(): {UNKNOWN_SCOPE}; prefer a typed schema.`)
		return { Kind = "Unknown" }
	elseif name == "EnumItem" then
		-- Packet sends an index into its Enums list followed by the value. Signet needs
		-- a codec for each enum.
		table.insert(
			notes,
			"Packet.EnumItem carries an EnumItem of any enum in Packet's Enums list; Signet's EnumItem codecs are per enum, so it became t.EnumItem.KeyCode: change it to the enum this field sends."
		)
		return { Kind = "EnumItem", EnumName = "KeyCode" }
	elseif name == "Region3" then
		table.insert(
			notes,
			"Packet.Region3 has no Signet codec; it became { Min = t.Vector3(), Max = t.Vector3() } (Packet sends the two corners): send and rebuild the corners at the call sites."
		)
		return {
			Kind = "Struct",
			Fields = { Max = { Kind = "Vector3" }, Min = { Kind = "Vector3" } },
			FieldOrder = { "Max", "Min" },
		}
	elseif STATIC[name] then
		table.insert(
			notes,
			`Packet.{name} sends an index into Packet's {name} list; it became t.Unknown() ({UNKNOWN_SCOPE}) without AllowUnknown (the source accepted only that list): spell the values with t.Literal(...).`
		)
		return { Kind = "Unknown", Unresolved = true }
	end
	table.insert(
		notes,
		`Packet.{name} is not a Packet 1.7 type (Packet reads it as nil); it became t.Unknown() without AllowUnknown: replace it with a t.* codec.`
	)
	return { Kind = "Unknown", Unresolved = true }
end

--- Converts a Packet token, an array written as { T } or a struct written as
--- { name = T }.
function Packet.Convert(value: any, notes: { string }): Node
	local name = tokenName(value)
	if name then
		return convertToken(name, notes)
	end
	local path = if type(value) == "table" then rawget(value, "__Path") else nil
	if type(value) ~= "table" or type(path) == "string" then
		table.insert(
			notes,
			if type(path) == "string"
				then `{path} comes from a module the converter does not follow; it became t.Unknown() without AllowUnknown, so Net.Define refuses it client-sent: write its t.* codec.`
				else `a {typeof(value)} value is not a Packet type; it became t.Unknown() without AllowUnknown.`
		)
		return { Kind = "Unknown", Unresolved = true }
	end
	local first = rawget(value, 1)
	local count = 0
	local mapKey: any = nil
	for key in value do
		count += 1
		if tokenName(key) or type(key) == "table" then
			mapKey = key
		end
	end
	if first ~= nil and count == 1 then
		table.insert(
			notes,
			"array: Packet counts with a u16; Signet defaults to 256 elements (t.Array(T, max) to change it)."
		)
		return { Kind = "Array", Item = Packet.Convert(first, notes) }
	end
	if mapKey ~= nil and count == 1 then
		table.insert(
			notes,
			"map: Packet 1.7 has no map type (it writes this table as a struct whose one field is named after the key type); it became t.Map, which Signet defaults to 64 entries (t.Map(K, V, max) to change it)."
		)
		return { Kind = "Map", Key = Packet.Convert(mapKey, notes), Value = Packet.Convert(value[mapKey], notes) }
	end
	local fields: { [string]: Node } = {}
	local order: { string } = {}
	for key, child in value do
		if type(key) ~= "string" then
			table.insert(notes, "a table type mixes array and struct keys; it became t.Unknown() without AllowUnknown.")
			return { Kind = "Unknown", Unresolved = true }
		end
		fields[key] = Packet.Convert(child, notes)
		table.insert(order, key)
	end
	table.sort(order)
	return { Kind = "Struct", Fields = fields, FieldOrder = order }
end

export type Options = {
	Name: string, -- define name (the module's stem)
	Source: string, -- shown in the header
	Sources: { string }?, -- game sources scanned for directions and handler names
}

local function has(sources: { string }, pattern: string): boolean
	for _, source in sources do
		if string.find(Scan.StripComments(source), pattern) then
			return true
		end
	end
	return false
end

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

--- Builds an Emit module from the recorded packets.
function Packet.Build(recorder: Recorder, returned: any, options: Options): Emit.Module
	local sources = options.Sources or {}
	local keyOf: { [any]: string } = {}
	if type(returned) == "table" then
		for key, value in returned do
			if type(key) == "string" then
				keyOf[value] = key
			end
		end
	end
	local members: { Emit.Member } = {}
	local moduleNotes: { string } = {}
	local packets = table.clone(recorder.Packets)
	table.sort(packets, function(a: Recording, b: Recording): boolean
		return a.Order < b.Order
	end)
	for _, recording in packets do
		local notes: { string } = {}
		local key = keyOf[recording.Object] or recording.Name
		local keys = if key == recording.Name then { key } else { key, recording.Name }
		local args: { Node } = {}
		for _, value in recording.Types do
			table.insert(args, Packet.Convert(value, notes))
		end
		local function seen(suffix: string): boolean
			for _, k in keys do
				if has(sources, "%f[%w_]" .. Scan.Escape(k) .. suffix) then
					return true
				end
			end
			return false
		end
		local kind: Model.MemberKind
		local argNames: { string }? = nil
		local response: Node? = nil
		local timeout: number? = nil
		if recording.Response then
			local values = recording.Response :: { any }
			if #values == 1 then
				response = Packet.Convert(values[1], notes)
			elseif #values == 0 then
				response = { Kind = "None" } :: Node
			else
				local fields: { [string]: Node } = {}
				local order: { string } = {}
				for i, value in values do
					fields[`Value{i}`] = Packet.Convert(value, notes)
					table.insert(order, `Value{i}`)
				end
				table.sort(order)
				response = { Kind = "Struct", Fields = fields, FieldOrder = order } :: Node
				table.insert(notes, "the response had several values; it became a struct { Value1, ... }.")
			end
			if seen("%.OnClientInvoke") then
				kind = "CallClient"
				argNames = names(sources, keys, "%.OnClientInvoke%s*=%s*", #args)
			else
				kind = "Call"
				argNames = names(sources, keys, "%.OnServerInvoke%s*=%s*", #args)
			end
			-- The shim keeps fields assigned by the module as plain keys on the packet
			-- object.
			local object = recording.Object
			local seconds = rawget(object, "ResponseTimeout")
			if type(seconds) == "number" then
				if seconds ~= seconds or seconds <= 0 then
					table.insert(
						notes,
						`ResponseTimeout {seconds} is not a positive number of seconds, so Signet's default Timeout (10 s, Packet's default too) applies.`
					)
				elseif seconds > Packet.TimeoutMax then
					timeout = Packet.TimeoutMax
					table.insert(
						notes,
						`Packet waited {if seconds == math.huge then "without a limit" else tostring(seconds) .. " s"} for the response; Signet's Timeout is at most {Packet.TimeoutMax} s, so it became {Packet.TimeoutMax}.`
					)
				else
					timeout = seconds
				end
			end
			if rawget(object, "ResponseTimeoutValue") ~= nil then
				table.insert(
					notes,
					"ResponseTimeoutValue has no equivalent: a timed-out Invoke raises in Signet; call Try and use the fallback value when it fails."
				)
			end
		else
			local toServer, toClient = seen("%.OnServerEvent"), seen("%.OnClientEvent")
			if toServer and not toClient then
				kind = "ToServer"
				argNames = names(sources, keys, "%.OnServerEvent:Connect%s*%(%s*", #args)
			elseif toClient and not toServer then
				kind = "ToClient"
				argNames = names(sources, keys, "%.OnClientEvent:Connect%s*%(%s*", #args)
			else
				kind = "Duplex"
				argNames = names(sources, keys, "%.OnServerEvent:Connect%s*%(%s*", #args)
					or names(sources, keys, "%.OnClientEvent:Connect%s*%(%s*", #args)
				table.insert(
					notes,
					if toServer
						then "listened on both realms, so it became a Duplex; split it into ToServer + ToClient if each direction carries different data."
						else "no OnServerEvent / OnClientEvent listener was found in the scanned sources; it became a Duplex. Pick ToServer or ToClient."
				)
			end
		end
		local tuple = #args > 1
		local member: Emit.Member = {
			Name = key,
			Namespace = {},
			Kind = kind,
			Delivery = "Reliable",
			Tuple = tuple,
			Args = if tuple then args else nil,
			ArgNames = if tuple then argNames else nil,
			Payload = if #args == 1 then args[1] else nil,
			Response = response,
			RateLimit = nil,
			Timeout = timeout,
			Notes = notes,
		}
		table.insert(members, member)
	end
	if #members == 0 then
		table.insert(moduleNotes, "the module created no packets; nothing was converted.")
	end
	table.insert(
		moduleNotes,
		'Packet sends every packet reliably. Move per-frame state (positions, aim) to Delivery = "Latest" and one-shot effects to "Unreliable".'
	)
	return {
		Name = options.Name,
		Source = options.Source,
		From = "packet",
		Aliases = {},
		Members = members,
		Notes = moduleNotes,
	}
end

return Packet
