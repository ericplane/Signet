--!strict
-- Projects each member's client and server methods for both type generators.

local Model = require("./Model")

type Node = Model.Node
type Member = Model.Member

local Faces = {}

export type TypeRef =
	-- Named types include Player, Group, Connection, GuardContext, CallContext and
	-- InvokeOptions.
	{ Tag: "Named", Name: string }
	-- The payload slot is Data, Request or Response.
	| { Tag: "Payload", Node: Node, Mode: "In" | "Out", Slot: string }
	| { Tag: "Players" } -- { Player }
	| { Tag: "Except" } -- Player | { Player }
	| { Tag: "Predicate" } -- (player: Player) -> boolean
	| { Tag: "List", Inner: TypeRef } -- { Inner }
	| { Tag: "Optional", Inner: TypeRef }
	| { Tag: "Result", Inner: TypeRef } -- CallResult<Inner>
	| { Tag: "Callback", Params: { Param }, Returns: { TypeRef } }
	| { Tag: "Boolean" }

export type Param = { Name: string, Type: TypeRef }

export type Fn = { Name: string, Params: { Param }, Returns: { TypeRef } }

export type Face = { Server: { Fn }, Client: { Fn } }

-- Declared result types keep the new solver from widening singleton tags in table
-- literals.
local function named(name: string): TypeRef
	return { Tag = "Named", Name = name }
end

local function payload(node: Node, mode: "In" | "Out", slot: string): TypeRef
	return { Tag = "Payload", Node = node, Mode = mode, Slot = slot }
end

local function param(name: string, ref: TypeRef): Param
	return { Name = name, Type = ref }
end

local PLAYER = named("Player")
local CONNECTION = named("Connection")
local GROUP = named("Group")
local BOOLEAN: TypeRef = { Tag = "Boolean" }

local function isNone(node: Node?): boolean
	return node == nil or node.Kind == "None"
end

--- Reports whether the response admits nil, so a handler may return nothing.
function Faces.AdmitsNil(node: Node): boolean
	return node.Kind == "None" or node.Kind == "Optional" or node.Kind == "Unknown"
end

-- Builds the payload parameters in the requested mode. A single value takes `data: T`,
-- a tuple keeps its named arguments and t.None takes none.
local function payloadParams(
	member: Member,
	node: Node?,
	args: { Node }?,
	names: { string }?,
	mode: "In" | "Out",
	slot: string
): { Param }
	if member.Tuple and args then
		local params: { Param } = {}
		local useNames = names ~= nil and #names == #args
		for i, arg in args do
			local name = if useNames then (names :: { string })[i] else `arg{i}`
			table.insert(params, param(name, payload(arg, mode, `Arg{i}`)))
		end
		return params
	end
	if isNone(node) then
		return {}
	end
	local paramName = if slot == "Data" then "data" elseif slot == "Request" then "request" else "value"
	return { param(paramName, payload(node :: Node, mode, slot)) }
end

local function types(params: { Param }): { TypeRef }
	local out: { TypeRef } = {}
	for _, item in params do
		table.insert(out, item.Type)
	end
	return out
end

local function prepend(first: Param, rest: { Param }): { Param }
	local out = { first }
	for _, item in rest do
		table.insert(out, item)
	end
	return out
end

local function append(rest: { Param }, last: Param): { Param }
	local out = table.clone(rest)
	table.insert(out, last)
	return out
end

local function fn(name: string, params: { Param }, returns: { TypeRef }): Fn
	return { Name = name, Params = params, Returns = returns }
end

local function callback(params: { Param }, returns: { TypeRef }): TypeRef
	return { Tag = "Callback", Params = params, Returns = returns }
end

local function listener(name: string, params: { Param }): Fn
	return fn(name, { param("callback", callback(params, {})) }, { CONNECTION })
end

local function serverListen(member: Member, dataOut: { Param }): { Fn }
	local withPlayer = prepend(param("player", PLAYER), dataOut)
	local guardParams = if member.Tuple then withPlayer else append(withPlayer, param("context", named("GuardContext")))
	return {
		listener("On", withPlayer),
		listener("Once", withPlayer),
		fn("Wait", {}, types(withPlayer)),
		fn("Guard", { param("guard", callback(guardParams, { BOOLEAN })) }, { CONNECTION }),
	}
end

local function serverFire(member: Member, dataIn: { Param }): { Fn }
	local fns = {
		fn("Fire", prepend(param("player", PLAYER), dataIn), {}),
		fn("FireAll", dataIn, {}),
		fn("FireList", prepend(param("players", { Tag = "Players" }), dataIn), {}),
		fn("FireExcept", prepend(param("except", { Tag = "Except" }), dataIn), {}),
		fn("FireFilter", prepend(param("predicate", { Tag = "Predicate" }), dataIn), {}),
		fn("FireGroup", prepend(param("group", GROUP), dataIn), {}),
	}
	if not member.Tuple and #dataIn == 1 then
		table.insert(fns, 3, fn("FireAllEach", { param("values", { Tag = "List", Inner = dataIn[1].Type }) }, {}))
	end
	return fns
end

local function clientListen(dataOut: { Param }): { Fn }
	return {
		listener("On", dataOut),
		listener("Once", dataOut),
		fn("Wait", {}, types(dataOut)),
	}
end

local function concat(...: { Fn }): { Fn }
	local out: { Fn } = {}
	for _, list in { ... } do
		for _, item in list do
			table.insert(out, item)
		end
	end
	return out
end

--- Returns both faces for one member. `names` are the tuple signature's parameter
--- names, when known.
function Faces.Of(member: Member, names: { string }?): Face
	local kind = member.Kind
	if kind == "ToServer" or kind == "ToClient" or kind == "Duplex" then
		local node, args = member.Schema, member.Args
		local dataIn = payloadParams(member, node, args, names, "In", "Data")
		local dataOut = payloadParams(member, node, args, names, "Out", "Data")
		if kind == "ToServer" then
			return { Server = serverListen(member, dataOut), Client = { fn("Fire", dataIn, {}) } }
		elseif kind == "ToClient" then
			return { Server = serverFire(member, dataIn), Client = clientListen(dataOut) }
		end
		return {
			Server = concat(serverFire(member, dataIn), serverListen(member, dataOut)),
			Client = concat({ fn("Fire", dataIn, {}) }, clientListen(dataOut)),
		}
	elseif kind == "Call" or kind == "CallClient" then
		local request, args = member.RequestSchema, member.Args
		local response = assert(member.ResponseSchema, "call without a response schema")
		local requestIn = payloadParams(member, request, args, names, "In", "Request")
		local requestOut = payloadParams(member, request, args, names, "Out", "Request")
		local responseIn = payload(response, "In", "Response")
		local responseOut = payload(response, "Out", "Response")
		-- In struct form a t.None request keeps its nil parameter, as in Types.luau.
		-- That allows Invoke(), Try() and handler(player).
		if not member.Tuple and isNone(request) then
			local noneNode: Node = request or { Kind = "None" }
			requestIn = { param("request", payload(noneNode, "In", "Request")) }
			requestOut = { param("request", payload(noneNode, "Out", "Request")) }
		end
		local options = param("options", { Tag = "Optional", Inner = named("InvokeOptions") } :: TypeRef)
		local callContext = param("call", named("CallContext"))
		if kind == "Call" then
			local handlerParams = prepend(param("player", PLAYER), requestOut)
			if not member.Tuple then
				handlerParams = append(handlerParams, callContext)
			end
			local guardParams = prepend(param("player", PLAYER), requestOut)
			if not member.Tuple then
				guardParams = append(guardParams, param("context", named("GuardContext")))
			end
			local invokeParams = if member.Tuple then requestIn else append(requestIn, options)
			return {
				Server = {
					fn("Handle", { param("handler", callback(handlerParams, { responseIn })) }, { CONNECTION }),
					fn("Guard", { param("guard", callback(guardParams, { BOOLEAN })) }, { CONNECTION }),
				},
				Client = {
					fn("Invoke", invokeParams, { responseOut }),
					fn("Try", invokeParams, { { Tag = "Result", Inner = responseOut } }),
				},
			}
		end
		local invokeParams = prepend(param("player", PLAYER), append(requestIn, options))
		return {
			Server = {
				fn("Invoke", invokeParams, { responseOut }),
				fn("Try", invokeParams, { { Tag = "Result", Inner = responseOut } }),
			},
			Client = {
				fn(
					"Handle",
					{ param("handler", callback(append(requestOut, callContext), { responseIn })) },
					{ CONNECTION }
				),
			},
		}
	end
	local node = assert(member.Schema, "value without a schema")
	local valueIn = param("value", payload(node, "In", "Value"))
	local valueOut = payload(node, "Out", "Value")
	local player = param("player", PLAYER)
	local group = param("group", GROUP)
	local server = {
		fn("Set", { valueIn }, {}),
		fn("SetFor", { player, valueIn }, {}),
		fn("ClearFor", { player }, {}),
		fn("SetForGroup", { group, valueIn }, {}),
		fn("ClearForGroup", { group }, {}),
		fn("Get", {}, { valueOut }),
		fn("GetFor", { player }, { valueOut }),
	}
	local observed = { param("value", valueOut), param("previous", { Tag = "Optional", Inner = valueOut }) }
	if member.Options.Delta and node.Kind == "Map" then
		local keys: TypeRef = { Tag = "List", Inner = payload(node.Key :: Node, "Out", "Key") }
		table.insert(observed, param("changed", { Tag = "Optional", Inner = keys }))
		local changes = param("changes", valueIn.Type)
		local removed = param("removed", { Tag = "Optional", Inner = { Tag = "List", Inner = named("unknown") } })
		table.insert(server, 2, fn("Patch", { changes, removed }, {}))
		table.insert(server, 4, fn("PatchFor", { player, changes, removed }, {}))
		table.insert(server, 7, fn("PatchForGroup", { group, changes, removed }, {}))
	end
	return {
		Server = server,
		Client = {
			fn("Get", {}, { valueOut }),
			listener("Observe", observed),
		},
	}
end

--- Splits "Ability.Cast" into { "Ability", "Cast" }.
function Faces.Segments(path: string): { string }
	return string.split(path, ".")
end

return Faces
