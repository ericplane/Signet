--!nocheck
-- Signet derives the public types for senders and receivers from shared schemas.

-- Read-only phantom fields make codecs covariant.
--[=[
	@within Net
	@type Codec<T> { read __T: T }
	@tag Definitions

	A schema describing how to validate and encode a value of type T.
]=]
export type Codec<T> = { read __T: T }
--[=[
	@within Net
	@type Codec2<O,I> { read __T: O, read __In: I }
	@tag Definitions

	A schema with receiver type O and sender type I.
]=]
export type Codec2<O, I> = { read __T: O, read __In: I }

-- Indexers are invariant, so collections that use just one or two of the three handle
-- forms need their own types. Maps keep the original read-only indexer too, so callers
-- can forward keys and store narrower values.
type function NetHandleInputs(out: type, original: type): type
	local ix, array = out:indexer(), original:is("singleton") and original:value()
	local item = if array then ix.readresult else ix.index
	local parts = if item:is("union") then item:components() else {}
	for _, part in parts do
		if part:is("extern") and tostring(part) == "InstanceHandle" then
			for i = 1, if #parts == 3 then 6 else #parts do
				local member = parts[i] or types.unionof(parts[i - 3], parts[i % 3 + 1])
				local key = if array then types.number else member
				local value = if array then member else ix.readresult
				out = types.unionof(out, types.newtable(nil, { index = key, readresult = value }))
				if not array and ix.readresult == item and i <= #parts then
					out = types.unionof(out, types.newtable(nil, { index = key, readresult = key }))
				end
			end
			return if original:is("table") then types.unionof(out, original) else out
		end
	end
	return out
end

-- Receivers get mutable values. Senders can supply extra fields and read-only values at
-- any depth.
export type function NetValue(schema: type, mode: type): type
	local senderMode = mode:is("singleton") and mode:value() == "in"
	local PHANTOM, PHANTOM_IN = types.singleton("__T"), types.singleton("__In")
	local MAX_DEPTH = 24

	local roCache: { [type]: type } = {}
	local function readOnlyProps(t: type, depth: number): type
		if depth > MAX_DEPTH then
			return t
		end
		if t:is("union") then
			local parts, changed = t:components(), false
			for i, part in parts do
				parts[i] = readOnlyProps(part, depth + 1)
				changed = changed or parts[i] ~= part
			end
			return if changed then types.unionof(table.unpack(parts)) else t
		end
		if not t:is("table") then
			return t
		end
		local cached = roCache[t]
		if cached ~= nil then
			return cached
		end
		local out = types.newtable()
		roCache[t] = out
		for key, prop in t:properties() do
			local v = prop.read or prop.write
			if v ~= nil then
				out:setreadproperty(key, readOnlyProps(v, depth + 1))
			end
		end
		local ix = t:indexer()
		if ix ~= nil then
			out:setindexer(ix.index, ix.readresult)
		end
		return out
	end

	local function go(t: type, path: string, depth: number, ro: boolean): type
		if depth > MAX_DEPTH then
			error(`Signet: schema is nested deeper than {MAX_DEPTH} levels at '{path}'`)
		end
		if t:is("extern") or t:is("any") then
			-- A misspelt codec such as t.Angel already has an error at the typo.
			return t
		end
		if t:is("table") then
			local phantom = t:readproperty(PHANTOM)
			if phantom ~= nil then
				if not ro then
					return phantom
				end
				local sender = t:readproperty(PHANTOM_IN)
				return if sender ~= nil then sender else readOnlyProps(phantom, 0)
			end
			local out = types.newtable()
			for key, prop in t:properties() do
				local v = prop.read or prop.write
				if v ~= nil then
					local name = if key:is("singleton") then tostring(key:value()) else "?"
					local field = go(v, `{path}.{name}`, depth + 1, ro)
					if ro then
						out:setreadproperty(key, field)
					else
						out:setproperty(key, field)
					end
				end
			end
			local ix = t:indexer()
			if ix ~= nil then
				if not ix.index:is("number") then
					error(`Signet: '{path}' has non-array keys; use t.Map(key, value) for dictionaries`)
				end
				out:setindexer(types.number, go(ix.readresult, `{path}[]`, depth + 1, ro))
				return if ro then NetHandleInputs(out, types.singleton(true)) else out
			end
			return out
		end
		error(`Signet: expected a codec (t.*) or a table of codecs at '{path}', got '{tostring(t)}'`)
	end

	return go(schema, "schema", 0, senderMode)
end

-- Each case becomes a member of a tagged union. For example, case A has type { Type:
-- "A", Value: A }.
type function NetVariant(cases: type, mode: type): type
	local ro = mode:is("singleton") and mode:value() == "in"
	local members: { type } = {}
	for key, prop in cases:properties() do
		local c = prop.read or prop.write
		if c == nil then
			error(`Signet: t.Variant case '{tostring(key:value())}' has no type`)
		end
		local member = types.newtable()
		local value = NetValue(c, mode)
		if ro then
			member:setreadproperty(types.singleton("Type"), key)
			member:setreadproperty(types.singleton("Value"), value)
		else
			member:setproperty(types.singleton("Type"), key)
			member:setproperty(types.singleton("Value"), value)
		end
		table.insert(members, member)
	end
	if #members == 0 then
		error("Signet: t.Variant needs at least one case")
	end
	local u = members[1]
	for i = 2, #members do
		u = types.unionof(u, members[i])
	end
	return u
end

-- Each realm sees only its own face of each member, even in nested namespaces.
type function NetSide(defs: type, side: type): type
	local key = types.singleton(if side:value() == "server" then "__server" else "__client")
	local PHANTOM = types.singleton("__T")
	local function go(t: type, path: string, depth: number): type
		if depth > 8 then
			error(`Signet: Net.Define: namespaces nested deeper than 8 levels at '{path}'`)
		end
		if t:is("any") then
			-- One bad entry must not hide the types of the other members.
			return t
		end
		if not t:is("table") then
			error(
				`Signet: Net.Define: '{path}' must be a Net.ToServer/ToClient/Duplex/Call/CallClient/Value definition or a namespace table`
			)
		end
		local face = t:readproperty(key)
		if face ~= nil then
			return face
		end
		if t:readproperty(PHANTOM) ~= nil then
			error(`Signet: Net.Define: '{path}' is a codec, not a definition; wrap it, e.g. Net.ToServer(...)`)
		end
		local out = types.newtable()
		for k, prop in t:properties() do
			local v = prop.read or prop.write
			if v ~= nil then
				local name = if k:is("singleton") then tostring(k:value()) else "?"
				out:setreadproperty(k, go(v, if path == "" then name else `{path}.{name}`, depth + 1))
			end
		end
		return out
	end
	return go(defs, "", 0)
end

-- A literal signature ends in a type pack. Only the fixed parameters count towards its
-- arity.
type function NetArgV(f: type, i: type): type
	if not f:is("function") then
		error(
			`Signet: the first argument must be an annotated function literal, e.g. function(slot: number) end, got '{tostring(
				f
			)}'`
		)
	end
	local p = f:parameters()
	local idx = tonumber(i:value())
	local x = if p.head ~= nil and idx ~= nil then p.head[idx] else nil
	if x == nil then
		return types.singleton(nil)
	end
	local codec = types.newtable()
	codec:setreadproperty(types.singleton("__T"), x)
	if x:is("extern") then
		return types.unionof(codec, x)
	end
	return codec
end

type function NetReadOnly(t: type): type
	local cache: { [type]: type } = {}
	local function go(x: type, depth: number): type
		if depth > 24 then
			return x
		end
		if x:is("union") then
			local parts: { type } = {}
			for _, part in x:components() do
				table.insert(parts, go(part, depth + 1))
			end
			local u = parts[1]
			for k = 2, #parts do
				u = types.unionof(u, parts[k])
			end
			return u
		end
		if not x:is("table") then
			return x
		end
		if x:indexer() ~= nil then
			return x
		end
		local hit = cache[x]
		if hit ~= nil then
			return hit
		end
		local out = types.newtable()
		cache[x] = out
		for key, prop in x:properties() do
			local v = prop.read or prop.write
			if v ~= nil then
				out:setreadproperty(key, go(v, depth + 1))
			end
		end
		return out
	end
	return go(t, 0)
end

type function NetSame(f: type, mode: type, rets: type): type
	if not f:is("function") then
		return types.any
	end
	local ro = mode:is("singleton") and mode:value() == "in"
	local c = types.copy(f)
	local p = f:parameters()
	local head: { type } = {}
	for _, x in p.head or {} do
		table.insert(head, if ro then NetReadOnly(x) else x)
	end
	c:setparameters(head, nil)
	if rets:is("singleton") and rets:value() == "none" then
		c:setreturns({}, nil)
	elseif not (rets:is("singleton") and rets:value() == "keep") then
		c:setreturns({ rets }, nil)
	end
	return c
end

type function NetPrefixed(f: type, first: type, proto: type, mode: type, rets: type): type
	if not f:is("function") then
		return types.any
	end
	local guard = mode:is("singleton") and mode:value() == "guard"
	local ro = mode:is("singleton") and mode:value() == "in"
	local c = types.copy(proto)
	local p = f:parameters()
	local head: { type } = { first }
	for _, x in p.head or {} do
		table.insert(head, if ro then NetReadOnly(x) else x)
	end
	c:setparameters(head, nil)
	if guard then
		c:setreturns({ types.boolean }, types.optional(types.string))
	elseif rets:is("singleton") and rets:value() == "none" then
		c:setreturns({}, nil)
	else
		c:setreturns({ rets }, nil)
	end
	return c
end

type function NetWait(f: type, first: type): type
	if not f:is("function") then
		return types.any
	end
	local head: { type } = {}
	if not first:is("nil") then
		table.insert(head, first)
	end
	for _, x in f:parameters().head or {} do
		table.insert(head, x)
	end
	return types.newfunction({}, { head = head })
end

-- An optional response lets the handler omit its return. Copy the prototype so the
-- editor keeps the parameter names.
type function NetHandler(proto: type, params: type, ret: type): type
	local c = types.copy(proto)
	local head: { type } = {}
	local i = 1
	while true do
		local p = params:readproperty(types.singleton(`a{i}`))
		if p == nil then
			break
		end
		table.insert(head, p)
		i += 1
	end
	c:setparameters(head, nil)
	local admitsNil = ret:is("nil")
	if ret:is("union") then
		for _, part in ret:components() do
			if part:is("nil") then
				admitsNil = true
			end
		end
	end
	if admitsNil then
		c:setreturns({}, ret)
	else
		c:setreturns({ ret }, nil)
	end
	return c
end
type ServerHandlerProto = (player: any, request: any, call: any) -> ()
type ClientHandlerProto = (request: any, call: any) -> ()

--[=[
	@within Net
	@type Infer<S> NetValue<S, "out">
	@tag Definitions

	The receiver's value type of a schema (a `t.*` codec, a table of codecs or an Instance class): what `On`
	callbacks, call handlers and `Get` see. `type Hit = Net.Infer<typeof(HitSchema)>`.
]=]
export type Infer<S> = NetValue<S, "out">
--[=[
	@within Net
	@type Input<S> NetValue<S, "in">
	@tag Definitions

	The sender's value type of a schema: the same shape, deeply read-only, so a received value can be sent on
	as is.
]=]
export type Input<S> = NetValue<S, "in">

--[=[
	@within Net
	@type Realm "Server" | "Client"
	@tag Definitions

	Which side a runtime runs on.
]=]
export type Realm = "Server" | "Client"

type ConnectionSelf = { read Connected: boolean }
--[=[
	@class Connection

	A subscription returned by `On`, `Once`, `Guard`, `Observe` and the lifecycle callbacks. Colon calls.
]=]
export type Connection = {
	--[=[
		@within Connection
		@method Disconnect
		@tag Lifecycle

		Stops the callback. Calling it again does nothing.
	]=]
	Disconnect: (self: ConnectionSelf) -> (),
	--[=[
		@within Connection
		@method Destroy
		@tag Lifecycle

		Disconnects this subscription. Use this alias with cleanup helpers that call Destroy.
	]=]
	Destroy: (self: ConnectionSelf) -> (),
	--[=[
		@within Connection
		@prop Connected boolean
		@tag Lifecycle

		False once disconnected.
	]=]
	read Connected: boolean,
}

type GroupSelf = { read Name: string }
--[=[
	@class Group

	A named server-side set of players (`Net.Group(name)`) for `FireGroup`, `SetForGroup` and `ClearForGroup`.
	Players leave it when they leave the game. Colon calls.
]=]
export type Group = {
	--[=[
		@within Group
		@prop Name string
		@tag Delivery
		@server

		The name passed to [Net.Group].
	]=]
	read Name: string,
	--[=[
		@within Group
		@method Add
		@tag Delivery
		@server
		@param player Player

		Adds the player to the group.
	]=]
	Add: (self: GroupSelf, player: Player) -> (),
	--[=[
		@within Group
		@method Remove
		@tag Delivery
		@server
		@param player Player

		Removes the player from the group.
	]=]
	Remove: (self: GroupSelf, player: Player) -> (),
	--[=[
		@within Group
		@method Has
		@tag Delivery
		@server
		@param player Player
		@return boolean

		Returns whether the player belongs to the group.
	]=]
	Has: (self: GroupSelf, player: Player) -> boolean,
	--[=[
		@within Group
		@method Players
		@tag Delivery
		@server
		@return { Player }

		A copy of the members.
	]=]
	Players: (self: GroupSelf) -> { Player },
	--[=[
		@within Group
		@method Count
		@tag Delivery
		@server
		@return number

		How many members it has.
	]=]
	Count: (self: GroupSelf) -> number,
	--[=[
		@within Group
		@method OnAdded
		@tag Delivery
		@server
		@param callback (player: Player) -> ()
		@return Connection

		Calls `callback(player)` when a player joins the group, and `OnRemoved`'s when one leaves it (`Remove`,
		`Clear`, `Destroy`, or leaving the game). It may yield; an error is logged (`LISTENER_ERROR`).
	]=]
	OnAdded: (self: GroupSelf, callback: (player: Player) -> ()) -> Connection,
	--[=[
		@within Group
		@method OnRemoved
		@tag Delivery
		@server
		@param callback (player: Player) -> ()
		@return Connection

		Connects a callback that receives each departing player.
	]=]
	OnRemoved: (self: GroupSelf, callback: (player: Player) -> ()) -> Connection,
	--[=[
		@within Group
		@method Clear
		@tag Delivery
		@server

		Removes every member; the group stays usable.
	]=]
	Clear: (self: GroupSelf) -> (),
	--[=[
		@within Group
		@method Destroy
		@tag Delivery
		@server

		Removes every member and frees the name: a later `Net.Group(name)` makes a new group. Any other method of
		a destroyed group raises.
	]=]
	Destroy: (self: GroupSelf) -> (),
}

type CancelTokenSelf = { read Cancelled: boolean }
--[=[
	@class CancelToken

	Ends calls using this token (`InvokeOptions.Cancel`) with `"Cancelled"` and removes unsent requests.
	An active handler can check `call.Cancelled`. Made by `Net.CancelToken()`. Colon calls.
]=]
export type CancelToken = {
	--[=[
		@within CancelToken
		@method Cancel
		@tag Calls

		Cancels calls using this token.
	]=]
	Cancel: (self: CancelTokenSelf) -> (),
	--[=[
		@within CancelToken
		@prop Cancelled boolean
		@tag Calls

		True after the token is cancelled.
	]=]
	read Cancelled: boolean,
}

type HandleSelf = { read Get: any }
--[=[
	@class Handle

	What a `t.Handle(class)` field receives: an engine InstanceHandle that survives streaming. Colon calls.
]=]
export type Handle<T> = {
	--[=[
		@within Handle
		@method Get
		@tag Lifecycle
		@return T?

		The instance when it is streamed in and of the declared class, else nil. Never yields.
	]=]
	Get: (self: HandleSelf) -> T?,
	--[=[
		@within Handle
		@method Wait
		@tag Lifecycle
		@yields
		@param timeout number?
		@return T?

		Yields until the instance streams in (or `timeout` seconds pass); nil on a timeout or a wrong class.
	]=]
	Wait: (self: HandleSelf, timeout: number?) -> T?,
}

--[=[
	@class Ticket

	A server-issued one-time token, carried by a `t.Ticket(scope)` field (8 bytes). Only [Server.Issue] makes
	one; it belongs to one player and scope. The server redeems it on arrival, before middleware, guards and
	handlers, and drops the record when it does not redeem (`Dropped.Ticket`): a made-up ticket strikes
	"Ticket" (High), one of another player or scope the same kind at Low, a used-up one reports Info
	"TicketReused", an expired or voided one is silent. `D` is the data bound to it, read back on the server
	with [Server.TicketData]; clients never see it.
]=]
export type Ticket<D = any> = { read __Ticket: "Ticket", read __Data: D }
--[=[
	@within Net
	@interface TicketOptions
	@tag Security
	.Expires number? -- Seconds until it can no longer be redeemed (default 60).
	.Uses number? -- Redemptions allowed (default 1; `math.huge`: any number until it expires).

	Options of [Server.Issue].
]=]
export type TicketOptions = {
	read Expires: number?,
	read Uses: number?,
}

--[=[
	@within Net
	@interface GuardContext
	@tag Security
	.Event string -- The definition's full name ("Combat.Hit").
	.Now number -- The server time (`Net.Now()`).
	.LastAccepted number -- When this player's last record of this definition passed every guard (0 before the first).

	The context a guard receives on struct faces and calls. One table is reused: read it during the call only.
]=]
export type GuardContext = {
	read Event: string,
	read Now: number,
	read LastAccepted: number,
}
--[=[
	@within Net
	@type Guard<O> (player: Player, data: O, context: GuardContext) -> (boolean, ...string?)
	@tag Security

	A guard: runs on the server before listeners and handlers; return true to accept the record. A refused
	record is dropped (`Dropped.Guard`), a refused call answers `"Rejected"`. Any other result refuses it too.
	A refusal may say why (`return false, "stunned"`): [Server.OnViolation] and [Debug.Why] show the text, the
	client never gets it. A guard must not yield: a yield is its error, raised at the yield, and refuses the record.
]=]
export type Guard<O> = (player: Player, data: O, context: GuardContext) -> (boolean, ...string?)

--[=[
	@within Net
	@interface InvokeOptions
	@tag Calls
	.Timeout number? -- Overrides the definition's Timeout for this call: seconds in (0, 60].
	.Cancel CancelToken? -- Cancels the call when the token is cancelled.
	.Key string? -- The idempotency key (1 to 64 bytes, a GUID) an `Idempotent = true` call requires: a repeat of the key gets the stored reply instead of running the handler again.

	Per-call options of `Invoke` and `Try`.
]=]
export type InvokeOptions = {
	read Timeout: number?,
	read Cancel: CancelToken?,
	read Key: string?,
}
--[=[
	@within Net
	@interface CallContext
	@tag Calls
	.Deadline number -- When the handler's budget ends, in server time (`Net.Now()`).
	.Cancelled boolean -- True once the caller cancelled. The client controls it: skip side-effect-free work only, never refund on it.
	.Key string? -- The `InvokeOptions.Key` of an `Idempotent = true` call: save it with a purchase to recognise the same attempt later. The client chose it.

	The handler's view of one call (the last handler argument).
]=]
export type CallContext = {
	read Deadline: number,
	read Cancelled: boolean,
	read Key: string?,
}
--[=[
	@within Net
	@type CallError "Timeout" | "RateLimited" | "Busy" | "Rejected" | "NoHandler" | "HandlerError" | "Disconnected" | "BadResponse" | "Cancelled"
	@tag Calls

	Why a call failed: "Timeout" (no reply in time), "RateLimited" (the call's RateLimit), "Busy" (InFlight
	calls of this function, or a full backlog), "Rejected" (a guard refused it, or the other side could not read
	the request), "NoHandler" (no Handle within min(Timeout, 5 s)), "HandlerError" (the handler raised, or its
	reply failed the response schema),
	"Disconnected" (the player left or re-keyed, or the server is closing), "BadResponse" (the reply failed
	the caller's checks), "Cancelled" (a CancelToken).
]=]
export type CallError =
	"Timeout"
	| "RateLimited"
	| "Busy"
	| "Rejected"
	| "NoHandler"
	| "HandlerError"
	| "Disconnected"
	| "BadResponse"
	| "Cancelled"
--[=[
	@within Net
	@type CallResult<R> { read Ok: true, read Value: R } | { read Ok: false, read Error: CallError }
	@tag Calls

	What `Try` returns: the response, or the transport failure as data. Narrow on `Ok` first.
]=]
export type CallResult<R> = { read Ok: true, read Value: R } | { read Ok: false, read Error: CallError }
--[=[
	@within Net
	@type DecodeResult<T> { read Ok: true, read Value: T } | { read Ok: false, read Error: string }
	@tag Definitions

	[Net.Decode] returns the decoded value or a reason the buffer failed validation.
]=]
export type DecodeResult<T> = { read Ok: true, read Value: T } | { read Ok: false, read Error: string }
--[=[
	@within Net
	@interface CallFailure
	@tag Calls
	.Error CallError -- Transport failure category.
	.Call string -- The definition's full name ("Shop.Buy").
	.Detail string? -- Extra detail, such as the handler's error message (Studio only).

	What `Invoke` raises on a transport failure (frozen; recognise it with [Net.IsCallFailure]). An invalid
	request raises an ordinary error instead: that is a bug in the caller.
]=]
export type CallFailure = {
	read Error: CallError,
	read Call: string,
	read Detail: string?,
}

--[=[
	@class ServerListener

	The server face of a client-to-server event ([Net.ToServer]).
]=]
export type ServerListener<O> = {
	--[=[
		@within ServerListener
		@function On
		@tag Delivery
		@server
		@param callback (player: Player, data: O) -> ()
		@return Connection

		Calls `callback` for every record that passed validation, tickets, middleware and the guards, in order.
	]=]
	On: (callback: (player: Player, data: O) -> ()) -> Connection,
	--[=[
		@within ServerListener
		@function Once
		@tag Delivery
		@server
		@param callback (player: Player, data: O) -> ()
		@return Connection

		Calls the callback for the next record, then disconnects.
	]=]
	Once: (callback: (player: Player, data: O) -> ()) -> Connection,
	--[=[
		@within ServerListener
		@function Wait
		@tag Delivery
		@server
		@yields
		@return Player
		@return O

		Yields until the next record arrives.
	]=]
	Wait: () -> (Player, O),
	--[=[
		@within ServerListener
		@function Guard
		@tag Security
		@server
		@param guard Guard<O>
		@return Connection

		Adds a server-side check that runs before every listener; see `Net.Guard`.
	]=]
	Guard: (guard: Guard<O>) -> Connection,
}
--[=[
	@class ClientFirer

	The client face of a client-to-server event ([Net.ToServer]).
]=]
export type ClientFirer<I> = {
	--[=[
		@within ClientFirer
		@function Fire
		@tag Delivery
		@client
		@param data I

		Queues the record for the next flush. Invalid data raises or drops it (`OnInvalid`).
	]=]
	Fire: (data: I) -> (),
}
--[=[
	@class ServerFirer

	The server face of a server-to-client event ([Net.ToClient]). Records queue and leave on the next flush.
]=]
export type ServerFirer<I> = {
	--[=[
		@within ServerFirer
		@function Fire
		@tag Delivery
		@server
		@param player Player
		@param data I

		Queues a record for the given player.
	]=]
	Fire: (player: Player, data: I) -> (),
	--[=[
		@within ServerFirer
		@function FireAll
		@tag Delivery
		@server
		@param data I

		Queues the value for every player. The broadcast policy controls how it travels.
	]=]
	FireAll: (data: I) -> (),
	--[=[
		@within ServerFirer
		@function FireAllEach
		@tag Delivery
		@server
		@param values { I }

		`FireAll` for each value of a list, in order: a snapshot of keyed `Latest` entities in one call.
	]=]
	FireAllEach: (values: { read [number]: I }) -> (),
	--[=[
		@within ServerFirer
		@function FireList
		@tag Delivery
		@server
		@param players { Player }
		@param data I

		Queues a record for each listed player.
	]=]
	FireList: (players: { Player }, data: I) -> (),
	--[=[
		@within ServerFirer
		@function FireExcept
		@tag Delivery
		@server
		@param except Player | { Player }
		@param data I

		Queues the value for everyone except the given player or list.
	]=]
	FireExcept: (except: Player | { Player }, data: I) -> (),
	--[=[
		@within ServerFirer
		@function FireFilter
		@tag Delivery
		@server
		@param predicate (player: Player) -> boolean
		@param data I

		Queues the value for players selected by the predicate. See [Net.Near].
	]=]
	FireFilter: (predicate: (player: Player) -> boolean, data: I) -> (),
	--[=[
		@within ServerFirer
		@function FireGroup
		@tag Delivery
		@server
		@param group Group
		@param data I

		Queues the value for members of the given group. See [Net.Group].
	]=]
	FireGroup: (group: Group, data: I) -> (),
}
--[=[
	@class ClientListener

	The client face of a server-to-client event ([Net.ToClient]).
]=]
export type ClientListener<O> = {
	--[=[
		@within ClientListener
		@function On
		@tag Delivery
		@client
		@param callback (data: O) -> ()
		@return Connection

		Calls `callback` for every record, in order. Records that arrive before the first listener are queued.
	]=]
	On: (callback: (data: O) -> ()) -> Connection,
	--[=[
		@within ClientListener
		@function Once
		@tag Delivery
		@client
		@param callback (data: O) -> ()
		@return Connection

		Calls the callback for the next record, then disconnects.
	]=]
	Once: (callback: (data: O) -> ()) -> Connection,
	--[=[
		@within ClientListener
		@function Wait
		@tag Delivery
		@client
		@yields
		@return O

		Yields until the next record arrives.
	]=]
	Wait: () -> O,
}
--[=[
	@class ServerDuplex

	The server face of a two-way event ([Net.Duplex]): a `ServerFirer` and a `ServerListener`.
]=]
export type ServerDuplex<I, O> = {
	--[=[
		@within ServerDuplex
		@function Fire
		@tag Delivery
		@server
		@param player Player
		@param data I

		Queues a record for the given player.
	]=]
	Fire: (player: Player, data: I) -> (),
	--[=[
		@within ServerDuplex
		@function FireAll
		@tag Delivery
		@server
		@param data I

		Queues the value for every player. The broadcast policy controls how it travels.
	]=]
	FireAll: (data: I) -> (),
	--[=[
		@within ServerDuplex
		@function FireAllEach
		@tag Delivery
		@server
		@param values { I }

		`FireAll` for each value of a list, in order: a snapshot of keyed `Latest` entities in one call.
	]=]
	FireAllEach: (values: { read [number]: I }) -> (),
	--[=[
		@within ServerDuplex
		@function FireList
		@tag Delivery
		@server
		@param players { Player }
		@param data I

		Queues a record for each listed player.
	]=]
	FireList: (players: { Player }, data: I) -> (),
	--[=[
		@within ServerDuplex
		@function FireExcept
		@tag Delivery
		@server
		@param except Player | { Player }
		@param data I

		Queues the value for everyone except the given player or list.
	]=]
	FireExcept: (except: Player | { Player }, data: I) -> (),
	--[=[
		@within ServerDuplex
		@function FireFilter
		@tag Delivery
		@server
		@param predicate (player: Player) -> boolean
		@param data I

		Queues the value for players selected by the predicate. See [Net.Near].
	]=]
	FireFilter: (predicate: (player: Player) -> boolean, data: I) -> (),
	--[=[
		@within ServerDuplex
		@function FireGroup
		@tag Delivery
		@server
		@param group Group
		@param data I

		Queues the value for members of the given group. See [Net.Group].
	]=]
	FireGroup: (group: Group, data: I) -> (),
	--[=[
		@within ServerDuplex
		@function On
		@tag Delivery
		@server
		@param callback (player: Player, data: O) -> ()
		@return Connection

		Calls `callback` for every record that passed validation, tickets, middleware and the guards, in order.
	]=]
	On: (callback: (player: Player, data: O) -> ()) -> Connection,
	--[=[
		@within ServerDuplex
		@function Once
		@tag Delivery
		@server
		@param callback (player: Player, data: O) -> ()
		@return Connection

		Calls the callback for the next record, then disconnects.
	]=]
	Once: (callback: (player: Player, data: O) -> ()) -> Connection,
	--[=[
		@within ServerDuplex
		@function Wait
		@tag Delivery
		@server
		@yields
		@return Player
		@return O

		Yields until the next record arrives.
	]=]
	Wait: () -> (Player, O),
	--[=[
		@within ServerDuplex
		@function Guard
		@tag Security
		@server
		@param guard Guard<O>
		@return Connection

		Adds a server-side check that runs before every listener; see `Net.Guard`.
	]=]
	Guard: (guard: Guard<O>) -> Connection,
}
--[=[
	@class ClientDuplex

	The client face of a two-way event ([Net.Duplex]): a `ClientFirer` and a `ClientListener`.
]=]
export type ClientDuplex<I, O> = {
	--[=[
		@within ClientDuplex
		@function Fire
		@tag Delivery
		@client
		@param data I

		Queues the record for the next flush. Invalid data raises or drops it (`OnInvalid`).
	]=]
	Fire: (data: I) -> (),
	--[=[
		@within ClientDuplex
		@function On
		@tag Delivery
		@client
		@param callback (data: O) -> ()
		@return Connection

		Calls `callback` for every record, in order. Records that arrive before the first listener are queued.
	]=]
	On: (callback: (data: O) -> ()) -> Connection,
	--[=[
		@within ClientDuplex
		@function Once
		@tag Delivery
		@client
		@param callback (data: O) -> ()
		@return Connection

		Calls the callback for the next record, then disconnects.
	]=]
	Once: (callback: (data: O) -> ()) -> Connection,
	--[=[
		@within ClientDuplex
		@function Wait
		@tag Delivery
		@client
		@yields
		@return O

		Yields until the next record arrives.
	]=]
	Wait: () -> O,
}

--[=[
	@class ServerResponder

	The server face of a client-to-server call ([Net.Call]).
]=]
export type ServerResponder<QO, RI> = {
	--[=[
		@within ServerResponder
		@function Handle
		@tag Calls
		@server
		@param handler (player: Player, request: QO, call: CallContext) -> RI
		@return Connection

		Sets the handler (one per call; a second Handle raises until the first is disconnected): `(player,
		request, call)`, the request `nil` for [t.None]. It may yield; its return value is the response (a
		[t.None] / [t.Optional] response needs no `return`). A handler that raises answers "HandlerError".
	]=]
	Handle: (handler: NetHandler<ServerHandlerProto, { a1: Player, a2: QO, a3: CallContext }, RI>) -> Connection,
	--[=[
		@within ServerResponder
		@function Guard
		@tag Security
		@server
		@param guard Guard<QO>
		@return Connection

		Adds a server-side check that runs before the handler; a refusal answers "Rejected".
	]=]
	Guard: (guard: Guard<QO>) -> Connection,
}
--[=[
	@class ClientRequester

	The client face of a client-to-server call ([Net.Call]). Both verbs yield.
]=]
export type ClientRequester<QI, RO> = {
	--[=[
		@within ClientRequester
		@function Invoke
		@tag Calls
		@client
		@yields
		@param request QI
		@param options InvokeOptions?
		@return RO

		Returns the response, or raises a `CallFailure` on a transport failure.
	]=]
	Invoke: (request: QI, options: InvokeOptions?) -> RO,
	--[=[
		@within ClientRequester
		@function Try
		@tag Calls
		@client
		@yields
		@param request QI
		@param options InvokeOptions?
		@return CallResult<RO>

		Returns the response or the transport failure as a `CallResult`; never raises for transport failures.
	]=]
	Try: (request: QI, options: InvokeOptions?) -> CallResult<RO>,
}
--[=[
	@class ServerRequester

	The server face of a server-to-client call ([Net.CallClient]). Both verbs yield. The response is client
	data: treat it as untrusted.
]=]
export type ServerRequester<QI, RO> = {
	--[=[
		@within ServerRequester
		@function Invoke
		@tag Calls
		@server
		@yields
		@param player Player
		@param request QI
		@param options InvokeOptions?
		@return RO

		Returns the response, or raises a `CallFailure` on a transport failure.
	]=]
	Invoke: (player: Player, request: QI, options: InvokeOptions?) -> RO,
	--[=[
		@within ServerRequester
		@function Try
		@tag Calls
		@server
		@yields
		@param player Player
		@param request QI
		@param options InvokeOptions?
		@return CallResult<RO>

		Returns the response or the transport failure as a `CallResult`; never raises for transport failures.
	]=]
	Try: (player: Player, request: QI, options: InvokeOptions?) -> CallResult<RO>,
}
--[=[
	@class ClientResponder

	The client face of a server-to-client call ([Net.CallClient]).
]=]
export type ClientResponder<QO, RI> = {
	--[=[
		@within ClientResponder
		@function Handle
		@tag Calls
		@client
		@param handler (request: QO, call: CallContext) -> RI
		@return Connection

		Sets the handler (one per call): `(request, call)`, the request `nil` for [t.None]; returns the response.
	]=]
	Handle: (handler: NetHandler<ClientHandlerProto, { a1: QO, a2: CallContext }, RI>) -> Connection,
}
--[=[
	@class ServerValue

	The server face of a replicated value ([Net.Value]): one value for everyone, with per-player and per-group
	overrides.
]=]
export type ServerValue<I, O> = {
	--[=[
		@within ServerValue
		@function Set
		@tag Values
		@server
		@param value I

		Sets the value everyone sees (unless a player or group override applies).
	]=]
	Set: (value: I) -> (),
	--[=[
		@within ServerValue
		@function Patch
		@tag Values
		@server
		@param changes I
		@param removed { unknown }?

		A `Delta = true` map only: sets the entries of `changes` and removes the keys listed in `removed` in the
		value everyone sees. No other entry is read, so the cost follows what changed, not the map's size.
	]=]
	Patch: (changes: I, removed: { unknown }?) -> (),
	--[=[
		@within ServerValue
		@function SetFor
		@tag Values
		@server
		@param player Player
		@param value I

		Overrides the value for one player.
	]=]
	SetFor: (player: Player, value: I) -> (),
	--[=[
		@within ServerValue
		@function PatchFor
		@tag Values
		@server
		@param player Player
		@param changes I
		@param removed { unknown }?

		A `Delta = true` map only: `Patch` on that player's override, made from the value it sees now if it has
		none.
	]=]
	PatchFor: (player: Player, changes: I, removed: { unknown }?) -> (),
	--[=[
		@within ServerValue
		@function ClearFor
		@tag Values
		@server
		@param player Player

		Removes that player's override.
	]=]
	ClearFor: (player: Player) -> (),
	--[=[
		@within ServerValue
		@function SetForGroup
		@tag Values
		@server
		@param group Group
		@param value I

		Overrides the value for a group's members.
	]=]
	SetForGroup: (group: Group, value: I) -> (),
	--[=[
		@within ServerValue
		@function PatchForGroup
		@tag Values
		@server
		@param group Group
		@param changes I
		@param removed { unknown }?

		A `Delta = true` map only: `Patch` on the group's override, made from everyone's value if it has none.
	]=]
	PatchForGroup: (group: Group, changes: I, removed: { unknown }?) -> (),
	--[=[
		@within ServerValue
		@function ClearForGroup
		@tag Values
		@server
		@param group Group

		Removes the group override.
	]=]
	ClearForGroup: (group: Group) -> (),
	--[=[
		@within ServerValue
		@function Get
		@tag Values
		@server
		@return O

		Returns the shared value.
	]=]
	Get: () -> O,
	--[=[
		@within ServerValue
		@function GetFor
		@tag Values
		@server
		@param player Player
		@return O

		Returns the value the specified player sees.
	]=]
	GetFor: (player: Player) -> O,
}
--[=[
	@class ClientValue

	The client face of a replicated value ([Net.Value]).
]=]
export type ClientValue<O> = {
	--[=[
		@within ClientValue
		@function Get
		@tag Values
		@client
		@return O

		Returns the current replicated value.
	]=]
	Get: () -> O,
	--[=[
		@within ClientValue
		@function Observe
		@tag Values
		@client
		@param callback (value: O, previous: O?, changed: { any }?) -> ()
		@return Connection

		Calls `callback` now with the current value, then on every change with the value it replaced (`previous`,
		nil on the first call). A change's call that yields goes on in a thread of its own; the other observers
		get the value at once. For a `Delta` map, `changed` lists the keys the update inserted, changed or
		removed. It is nil when the whole map came (the first call, a keyframe) and for every other value.
	]=]
	Observe: (callback: (value: O, previous: O?, changed: { any }?) -> ()) -> Connection,
}

type PlayerName = (player: any) -> ()
type PlayersName = (players: any) -> ()
type ExceptName = (except: any) -> ()
type PredicateName = (predicate: any) -> ()
type GroupName = (group: any) -> ()

--[=[
	@within Net
	@interface ServerListenerArgs<F>
	@tag Definitions
	.On (callback: NetPrefixed<F, Player, PlayerName, "out", "none">) -> Connection -- Positional form of [ServerListener.On].
	.Once (callback: NetPrefixed<F, Player, PlayerName, "out", "none">) -> Connection -- Positional form of [ServerListener.Once].
	.Wait NetWait<F, Player> -- Positional form of [ServerListener.Wait].
	.Guard (guard: NetPrefixed<F, Player, PlayerName, "guard", "none">) -> Connection -- Positional form of [ServerListener.Guard].

	The server face of a tuple client-to-server event (`Net.ToServerArgs`): the signature's parameters follow
	the player. Tuple guards receive no context.
]=]
export type ServerListenerArgs<F> = {
	On: (callback: NetPrefixed<F, Player, PlayerName, "out", "none">) -> Connection,
	Once: (callback: NetPrefixed<F, Player, PlayerName, "out", "none">) -> Connection,
	Wait: NetWait<F, Player>,
	Guard: (guard: NetPrefixed<F, Player, PlayerName, "guard", "none">) -> Connection,
}
--[=[
	@within Net
	@interface ClientFirerArgs<F>
	@tag Definitions
	.Fire NetSame<F, "in", "none"> -- Positional form of [ClientFirer.Fire].

	The client face of a tuple client-to-server event (`Net.ToServerArgs`).
]=]
export type ClientFirerArgs<F> = { Fire: NetSame<F, "in", "none"> }
--[=[
	@within Net
	@interface ServerFirerArgs<F>
	@tag Definitions
	.Fire NetPrefixed<F, Player, PlayerName, "in", "none"> -- Positional form of [ServerFirer.Fire].
	.FireAll NetSame<F, "in", "none"> -- Positional form of [ServerFirer.FireAll].
	.FireList NetPrefixed<F, { Player }, PlayersName, "in", "none"> -- Positional form of [ServerFirer.FireList].
	.FireExcept NetPrefixed<F, Player | { Player }, ExceptName, "in", "none"> -- Positional form of [ServerFirer.FireExcept].
	.FireFilter NetPrefixed<F, (player: Player) -> boolean, PredicateName, "in", "none"> -- Positional form of [ServerFirer.FireFilter].
	.FireGroup NetPrefixed<F, Group, GroupName, "in", "none"> -- Positional form of [ServerFirer.FireGroup].

	The server face of a tuple server-to-client event (`Net.ToClientArgs`).
]=]
export type ServerFirerArgs<F> = {
	Fire: NetPrefixed<F, Player, PlayerName, "in", "none">,
	FireAll: NetSame<F, "in", "none">,
	FireList: NetPrefixed<F, { Player }, PlayersName, "in", "none">,
	FireExcept: NetPrefixed<F, Player | { Player }, ExceptName, "in", "none">,
	FireFilter: NetPrefixed<F, (player: Player) -> boolean, PredicateName, "in", "none">,
	FireGroup: NetPrefixed<F, Group, GroupName, "in", "none">,
}
--[=[
	@within Net
	@interface ClientListenerArgs<F>
	@tag Definitions
	.On (callback: NetSame<F, "out", "none">) -> Connection -- Positional form of [ClientListener.On].
	.Once (callback: NetSame<F, "out", "none">) -> Connection -- Positional form of [ClientListener.Once].
	.Wait NetWait<F, nil> -- Positional form of [ClientListener.Wait].

	The client face of a tuple server-to-client event (`Net.ToClientArgs`).
]=]
export type ClientListenerArgs<F> = {
	On: (callback: NetSame<F, "out", "none">) -> Connection,
	Once: (callback: NetSame<F, "out", "none">) -> Connection,
	Wait: NetWait<F, nil>,
}
-- F supplies the tuple's argument names and the codec supplies the response type.
--[=[
	@within Net
	@interface ServerResponderArgs<F,RI>
	@tag Definitions
	.Handle (handler: NetPrefixed<F, Player, PlayerName, "out", RI>) -> Connection -- Positional form of [ServerResponder.Handle].
	.Guard (guard: NetPrefixed<F, Player, PlayerName, "guard", "none">) -> Connection -- Positional form of [ServerResponder.Guard].

	The server face of a tuple call (`Net.CallArgs`): the handler gets the player, then the signature's
	parameters (no call context).
]=]
export type ServerResponderArgs<F, RI> = {
	Handle: (handler: NetPrefixed<F, Player, PlayerName, "out", RI>) -> Connection,
	Guard: (guard: NetPrefixed<F, Player, PlayerName, "guard", "none">) -> Connection,
}
--[=[
	@within Net
	@interface ClientRequesterArgs<F,RO>
	@tag Definitions
	.Invoke NetSame<F, "in", RO> -- Positional form of [ClientRequester.Invoke].
	.Try NetSame<F, "in", CallResult<RO>> -- Positional form of [ClientRequester.Try].

	The client face of a tuple call (`Net.CallArgs`). Tuple calls take no InvokeOptions.
]=]
export type ClientRequesterArgs<F, RO> = {
	Invoke: NetSame<F, "in", RO>,
	Try: NetSame<F, "in", CallResult<RO>>,
}

--[=[
	@within Net
	@type Definition<S,C> { read __server: S, read __client: C }
	@tag Definitions

	A definition ([Net.ToServer], [Net.Call], ...): the server face type `S` and the client face type `C`,
	read off by [Net.Define]. Never exists at runtime as these fields.
]=]
export type Definition<S, C> = { read __server: S, read __client: C }
--[=[
	@within Net
	@interface Bundle<D>
	@tag Definitions
	.Server NetSide<D, "server"> -- Definitions projected onto their server faces.
	.Client NetSide<D, "client"> -- Definitions projected onto their client faces.

	What [Net.Define] returns: `Server` and `Client`, each the definitions (and nested namespaces) projected
	onto that realm's faces. Reading the other realm's side raises.
]=]
export type Bundle<D> = { read Server: NetSide<D, "server">, read Client: NetSide<D, "client"> }

-- Older solvers need only named aliases if the type functions run here.
--[=[
	@within Net
	@type ToServerDefinition<S> Definition<ServerListener<Infer<S>>, ClientFirer<Input<S>>>
	@tag Definitions

	The paired server and client faces declared by [Net.ToServer].
]=]
export type ToServerDefinition<S> = Definition<ServerListener<NetValue<S, "out">>, ClientFirer<NetValue<S, "in">>>
--[=[
	@within Net
	@type ToClientDefinition<S> Definition<ServerFirer<Input<S>>, ClientListener<Infer<S>>>
	@tag Definitions

	The paired server and client faces declared by [Net.ToClient].
]=]
export type ToClientDefinition<S> = Definition<ServerFirer<NetValue<S, "in">>, ClientListener<NetValue<S, "out">>>
--[=[
	@within Net
	@type DuplexDefinition<S> Definition<ServerDuplex<Input<S>, Infer<S>>, ClientDuplex<Input<S>, Infer<S>>>
	@tag Definitions

	The paired server and client faces declared by [Net.Duplex].
]=]
export type DuplexDefinition<S> = Definition<
	ServerDuplex<NetValue<S, "in">, NetValue<S, "out">>,
	ClientDuplex<NetValue<S, "in">, NetValue<S, "out">>
>
--[=[
	@within Net
	@type CallDefinition<Q,R> Definition<ServerResponder<Infer<Q>, Input<R>>, ClientRequester<Input<Q>, Infer<R>>>
	@tag Definitions

	The paired server and client faces declared by [Net.Call].
]=]
export type CallDefinition<Q, R> = Definition<
	ServerResponder<NetValue<Q, "out">, NetValue<R, "in">>,
	ClientRequester<NetValue<Q, "in">, NetValue<R, "out">>
>
--[=[
	@within Net
	@type CallClientDefinition<Q,R> Definition<ServerRequester<Input<Q>, Infer<R>>, ClientResponder<Infer<Q>, Input<R>>>
	@tag Definitions

	The paired server and client faces declared by [Net.CallClient].
]=]
export type CallClientDefinition<Q, R> = Definition<
	ServerRequester<NetValue<Q, "in">, NetValue<R, "out">>,
	ClientResponder<NetValue<Q, "out">, NetValue<R, "in">>
>
--[=[
	@within Net
	@type ValueDefinition<S> Definition<ServerValue<Input<S>, Infer<S>>, ClientValue<Infer<S>>>
	@tag Definitions

	The paired server and client faces declared by [Net.Value].
]=]
export type ValueDefinition<S> = Definition<
	ServerValue<NetValue<S, "in">, NetValue<S, "out">>,
	ClientValue<NetValue<S, "out">>
>

-- Currying fixes F before the solver works out the argument codec types.
--[=[
	@within Net
	@type ArgsCodecs<F,D> ( a: NetArgV<F, "1">, b: NetArgV<F, "2">, c: NetArgV<F, "3">, d: NetArgV<F, "4">, e: NetArgV<F, "5">, f: NetArgV<F, "6">, g: NetArgV<F, "7">, h: NetArgV<F, "8"> ) -> D
	@tag Definitions

	Binds codecs in the positional order of the signature F and returns the definition D.
]=]
export type ArgsCodecs<F, D> = (
	a: NetArgV<F, "1">,
	b: NetArgV<F, "2">,
	c: NetArgV<F, "3">,
	d: NetArgV<F, "4">,
	e: NetArgV<F, "5">,
	f: NetArgV<F, "6">,
	g: NetArgV<F, "7">,
	h: NetArgV<F, "8">
) -> D
--[=[
	@within Net
	@type ToServerArgsCodecs<F> ArgsCodecs<F, Definition<ServerListenerArgs<F>, ClientFirerArgs<F>>>
	@tag Definitions

	The function returned by [Net.ToServerArgs]. Pass the positional argument codecs in signature order.
]=]
export type ToServerArgsCodecs<F> = ArgsCodecs<F, Definition<ServerListenerArgs<F>, ClientFirerArgs<F>>>
--[=[
	@within Net
	@type ToClientArgsCodecs<F> ArgsCodecs<F, Definition<ServerFirerArgs<F>, ClientListenerArgs<F>>>
	@tag Definitions

	The function returned by [Net.ToClientArgs]. Pass the positional argument codecs in signature order.
]=]
export type ToClientArgsCodecs<F> = ArgsCodecs<F, Definition<ServerFirerArgs<F>, ClientListenerArgs<F>>>
--[=[
	@within Net
	@type CallArgsCodecs<F> <R>( response: R, a: NetArgV<F, "1">, b: NetArgV<F, "2">, c: NetArgV<F, "3">, d: NetArgV<F, "4">, e: NetArgV<F, "5">, f: NetArgV<F, "6">, g: NetArgV<F, "7"> ) -> Definition<ServerResponderArgs<F, Input<R>>, ClientRequesterArgs<F, Infer<R>>>
	@tag Definitions

	The function returned by [Net.CallArgs]. Pass the response codec first, then the positional argument
	codecs in signature order.
]=]
export type CallArgsCodecs<F> = <R>(
	response: R,
	a: NetArgV<F, "1">,
	b: NetArgV<F, "2">,
	c: NetArgV<F, "3">,
	d: NetArgV<F, "4">,
	e: NetArgV<F, "5">,
	f: NetArgV<F, "6">,
	g: NetArgV<F, "7">
) -> Definition<ServerResponderArgs<F, NetValue<R, "in">>, ClientRequesterArgs<F, NetValue<R, "out">>>

--[=[
	@within Net
	@type OptionalCodec<S> Codec2<Infer<S>?, Input<S>?>
	@tag Definitions

	The codec returned by [t.Optional].
]=]
export type OptionalCodec<S> = Codec2<NetValue<S, "out">?, NetValue<S, "in">?>
--[=[
	@within Net
	@type ArrayCodec<S> Codec2<{ Infer<S> }, { read [number]: Input<S> }>
	@tag Definitions

	The codec returned by [t.Array].
]=]
export type ArrayCodec<S> = Codec2<{ NetValue<S, "out"> }, { read [number]: NetValue<S, "in"> }>
type MapInput<K, V> = NetHandleInputs<{ read [Input<K>]: Input<V> }, { read [Infer<K>]: Input<V> }>
--[=[
	@within Net
	@type MapCodec<K,V> Codec2<{ [Infer<K>]: Infer<V> }, { read [Input<K>]: Input<V> }>
	@tag Definitions

	The codec returned by [t.Map].
]=]
export type MapCodec<K, V> = Codec2<{ [Infer<K>]: Infer<V> }, MapInput<K, V>>
--[=[
	@within Net
	@type SetCodec<K> Codec2<{ [Infer<K>]: true }, { read [Input<K>]: true }>
	@tag Definitions

	The codec returned by [t.Set].
]=]
export type SetCodec<K> = Codec2<{ [Infer<K>]: true }, NetHandleInputs<{ read [Input<K>]: true }, false>>
--[=[
	@within Net
	@type StructCodec<F> Codec2<Infer<F>, Input<F>>
	@tag Definitions

	The codec returned by [t.Struct].
]=]
export type StructCodec<F> = Codec2<NetValue<F, "out">, NetValue<F, "in">>
--[=[
	@within Net
	@type VariantCodec<F> Codec2<NetVariant<F, "out">, NetVariant<F, "in">>
	@tag Definitions

	The codec returned by [t.Variant].
]=]
export type VariantCodec<F> = Codec2<NetVariant<F, "out">, NetVariant<F, "in">>
--[=[
	@within Net
	@type EitherCodec<A,B> Codec2<Infer<A> | Infer<B>, Input<A> | Input<B>>
	@tag Definitions

	The codec returned by [t.Either].
]=]
export type EitherCodec<A, B> = Codec2<NetValue<A, "out"> | NetValue<B, "out">, NetValue<A, "in"> | NetValue<B, "in">>
--[=[
	@within Net
	@type ResultCodec<V,E> Codec2<{ Ok: true, Value: Infer<V> } | { Ok: false, Error: Infer<E> }, { read Ok: true, read Value: Input<V> } | { read Ok: false, read Error: Input<E> }>
	@tag Definitions

	The codec returned by [t.Result].
]=]
export type ResultCodec<V, E> = Codec2<
	{ Ok: true, Value: NetValue<V, "out"> } | { Ok: false, Error: NetValue<E, "out"> },
	{ read Ok: true, read Value: NetValue<V, "in"> } | { read Ok: false, read Error: NetValue<E, "in"> }
>
--[=[
	@within Net
	@type HandleCodec<C> Codec2<Handle<C>, C | InstanceHandle | Handle<C>>
	@tag Definitions

	The codec returned by [t.Handle].
]=]
export type HandleCodec<C> = Codec2<Handle<C>, C | InstanceHandle | Handle<C>>
--[=[
	@within Net
	@type WrapToWire<S,T> (value: T) -> Input<S>
	@tag Definitions

	Converts an outgoing game value into the value accepted by the wire codec. See [t.Wrap].
]=]
export type WrapToWire<S, T> = (value: T) -> NetValue<S, "in">
--[=[
	@within Net
	@type WrapFromWire<S,T> (wire: Infer<S>) -> T
	@tag Definitions

	Converts a validated wire value into a game value. See [t.Wrap].
]=]
export type WrapFromWire<S, T> = (wire: NetValue<S, "out">) -> T
--[=[
	@within Net
	@type RefineCheck<S> (value: Infer<S>) -> boolean
	@tag Definitions

	Checks a value for [t.Refine], as it arrives. Returning false rejects it.
]=]
export type RefineCheck<S> = (value: NetValue<S, "out">) -> boolean

--[=[
	@within Net
	@interface RateLimit
	@tag Delivery
	.PerSecond number -- Tokens replenished per second.
	.Burst number? -- Maximum tokens available at once.

	A token bucket per player and definition: `PerSecond` sustained, `Burst` at once (default max(1, 2 x PerSecond)).
	PerSecond is at most the server's Server.Limits.EventsPerSecond (600 by default). The client holds back
	what the server would refuse.
]=]
export type RateLimit = { read PerSecond: number, read Burst: number? }
--[=[
	@within Net
	@interface CpuBudget
	@tag Security
	.PerSecond number -- Handler CPU seconds allowed per second.
	.Burst number? -- Maximum accumulated handler CPU allowance in seconds.

	Handler CPU seconds per player: `PerSecond` sustained, `Burst` at once (default 25 x PerSecond). It meters
	middleware, guards, listeners and call handlers until their first yield; a player past it has later frames
	wait (never dropped first) and gets an Info "HandlerCpu" report.
]=]
export type CpuBudget = { read PerSecond: number, read Burst: number? }
--[=[
	@within Net
	@type RatePreset "Default" | "Input" | "Action" | "Economy" | "Chat" | "Upload" | "Rpc"
	@tag Delivery

	Named rate limits (per second / burst): "Default" 60 / 120, "Input" 60 / 300, "Action" 10 / 20, "Economy"
	2 / 4, "Chat" 2 / 5, "Upload" 1 / 4, "Rpc" 20 / 40.
]=]
export type RatePreset = "Default" | "Input" | "Action" | "Economy" | "Chat" | "Upload" | "Rpc"
--[=[
	@within Net
	@type Delivery "Reliable" | "Unreliable" | "Latest" | "Unordered"
	@tag Delivery

	"Reliable" (ordered, the default), "Unreliable" (datagrams that may be lost), "Latest" (unreliable; only
	the newest record per `LatestKey` counts), "Unordered" (exactly once and in no order: a copy travels on
	each channel and the first to arrive is delivered, so a lost packet does not hold the event; it must fit a
	datagram).
]=]
export type Delivery = "Reliable" | "Unreliable" | "Latest" | "Unordered"
--[=[
	@within Net
	@type Priority "High" | "Normal" | "Low" | "Bulk"
	@tag Delivery

	"High" (unreliable / latest only), "Normal", "Low" (may be shed after `Server.LowMaxAge`, never
	reordered), "Bulk" (server-sent reliable, ordered only among bulk records).
]=]
export type Priority = "High" | "Normal" | "Low" | "Bulk"
--[=[
	@within Net
	@type BroadcastPolicy "Auto" | "Always" | "Never"
	@tag Delivery

	How `FireAll` travels: "Auto" sends unicast copies up to 256 B and one sealed broadcast above; "Always"
	and "Never" force one way.
]=]
export type BroadcastPolicy = "Auto" | "Always" | "Never"
--[=[
	@within Net
	@type InvalidPolicy "Error" | "Drop"
	@tag Definitions

	What a send with invalid data does: "Error" raises (the Studio default), "Drop" drops it with a throttled
	SEND_INVALID log (the live default).
]=]
export type InvalidPolicy = "Error" | "Drop"
--[=[
	@within Net
	@interface EventOptions
	@tag Definitions
	.Delivery Delivery? -- Default "Reliable". Part of the define hash.
	.LatestKey string? -- For "Latest" struct payloads: a scalar field (an entity id) that keeps one newest record per value.
	.Refresh number? -- Server-sent "Latest" only: seconds (0.1 to 3600) after which a key that has not gone out is sent again, which bounds how long a lost datagram leaves a client stale; a byte-identical refire within it is not sent.
	.Priority Priority? -- Default "Normal".
	.RateLimit (RateLimit | RatePreset)? -- Admission of client-sent records (default "Default": 60 per second, burst 120).
	.Cost number? -- Weight charged against the player's global event budget (default 1).
	.QueueBeforeReady boolean? -- Queue records sent before the player is ready (default true, except Priority "Low").
	.Hot boolean? -- Keeps a 1-byte wire id for this member. Part of the define hash.
	.Broadcast BroadcastPolicy? -- Default "Auto".
	.Chunk boolean? -- Net.ToClient only: splits an Unreliable top-level array over datagrams instead of refusing its size.
	.OnInvalid InvalidPolicy? -- Default "Error" in Studio, "Drop" live.
	.AllowUnknown boolean? -- Allows [t.Unknown] in a client-sent schema (refused by default).
	.AllowCustom boolean? -- Allows [t.Custom] in a client-sent schema (refused by default: its reader runs on attacker bytes).
	.HandlerCpu CpuBudget? -- Client-sent events: their own per-player handler budget (else `Server.HandlerCpu`).
	.Validated ("Handler" | "Middleware")? -- Client-sent events: "Handler" says the listener checks what the client sends, "Middleware" that an inbound [Net.Use] hook does; either clears the event's `NoGuard` finding in [Debug.Audit]. It enforces nothing and is not part of the define hash.

	Options of [Net.ToServer], [Net.ToClient], [Net.Duplex] and their `*Args` forms.
]=]
export type EventOptions = {
	read Delivery: Delivery?,
	read LatestKey: string?,
	read Refresh: number?,
	read Priority: Priority?,
	read RateLimit: (RateLimit | RatePreset)?,
	read Cost: number?,
	read QueueBeforeReady: boolean?,
	read Hot: boolean?,
	read Broadcast: BroadcastPolicy?,
	read Chunk: boolean?,
	read OnInvalid: InvalidPolicy?,
	read AllowUnknown: boolean?,
	read AllowCustom: boolean?,
	read HandlerCpu: CpuBudget?,
	read Validated: ("Handler" | "Middleware")?,
}
--[=[
	@within Net
	@interface CallOptions
	@tag Calls
	.Timeout number? -- The handler's budget in seconds, in (0, 60] (default 10). The caller's deadline adds a ping allowance.
	.RateLimit (RateLimit | RatePreset)? -- [Net.Call] only: admission of requests (default "Rpc" = 20 per second, burst 40).
	.InFlight number? -- Calls of this function in flight per player, 1 to 16 (default 4); more answer "Busy".
	.Idempotent boolean? -- Replays the stored reply for a repeated `InvokeOptions.Key` (purchases); every Invoke then needs a Key.
	.CancelOnTimeout boolean? -- `task.cancel` the handler thread at the deadline (not with Idempotent).
	.Cost number? -- [Net.Call] only: weight charged against the player's global event budget (default 1).
	.AllowUnknown boolean? -- Allows [t.Unknown] in the client-sent side: a Call's request or a CallClient's response.
	.AllowCustom boolean? -- Allows [t.Custom] in the client-sent side: a Call's request or a CallClient's response.
	.HandlerCpu CpuBudget? -- [Net.Call] only: its own per-player handler budget (else `Server.HandlerCpu`).
	.Validated ("Handler" | "Middleware")? -- [Net.Call] only: "Handler" says the handler checks the request, "Middleware" that an inbound [Net.Use] hook does; either clears the call's `NoGuard` finding in [Debug.Audit]. It enforces nothing and is not part of the define hash.

	Options of [Net.Call], [Net.CallClient] and [Net.CallArgs].
]=]
export type CallOptions = {
	read Timeout: number?,
	read RateLimit: (RateLimit | RatePreset)?,
	read InFlight: number?,
	read Idempotent: boolean?,
	read CancelOnTimeout: boolean?,
	read Cost: number?,
	read AllowUnknown: boolean?,
	read AllowCustom: boolean?,
	read HandlerCpu: CpuBudget?,
	read Validated: ("Handler" | "Middleware")?,
}
--[=[
	@within Net
	@interface ValueOptions
	@tag Definitions
	.Default unknown -- The initial value, checked against the schema at [Net.Define] (default: the schema's zero value).
	.OnInvalid InvalidPolicy? -- How to handle an invalid value on send.
	.Delta boolean? -- Send only what changed: after a keyframe, each update carries the changed top-level fields (of the struct, or of each array element or map entry) as lossless deltas against the version the client holds; a map (`t.Map(K, struct)`) also sends its inserted and removed keys. For a struct, array or map value without Instance references or [t.Unknown], map keys being numbers, strings, enums or Bools; part of the define hash. The client's value is read-only, and an element that did not change is the same table as before.

	Options of [Net.Value].
]=]
export type ValueOptions = {
	read Default: unknown,
	read OnInvalid: InvalidPolicy?,
	read Delta: boolean?,
}
--[=[
	@within Net
	@type Audience "Everyone" | "Granted"
	@tag Definitions

	Who may use a define: "Everyone", or "Granted" (only players given [Server.Grant]).
]=]
export type Audience = "Everyone" | "Granted"
--[=[
	@within Net
	@interface DefineOptions
	@tag Definitions
	.Audience Audience? -- Default: where the module lives ("Granted" in ServerStorage or ServerScriptService, "Everyone" in the replicated services).
	.Lazy boolean? -- Never hold broadcast records for players whose client has not required this define.
	.Types { DefineHash: string }? -- The generated `<Define>.types` module (`signet types --luau`); a stale one warns TYPES_STALE in Studio.

	Options of [Net.Define].
]=]
export type DefineOptions = {
	read Audience: Audience?,
	read Lazy: boolean?,
	read Types: { read DefineHash: string }?,
}
--[=[
	@within Net
	@interface IterOptions
	@tag Definitions
	.Max number? -- Records queued for the event (default 1,024, shared fairly between players); overflow is `Dropped.Iter`.

	Options of [Net.Iter].
]=]
export type IterOptions = {
	read Max: number?,
}
--[=[
	@within Net
	@interface OnLogOptions
	@tag Definitions
	.Replace boolean? -- While this sink is connected, Signet's own output (its `warn` lines, and `print` in Studio) is off: the sink owns every record.

	[Net.OnLog] options.
]=]
export type OnLogOptions = {
	read Replace: boolean?,
}

--[=[
	@within Net
	@type Severity "Info" | "Low" | "High" | "Critical"
	@tag Security

	How serious a violation is: "Info" 0 points, "Low" 1 (low points alone never reach quarantine), "High" 8,
	"Critical" 32 (a score of 32 quarantines).
]=]
export type Severity = "Info" | "Low" | "High" | "Critical"
--[=[
	@within Net
	@type ViolationKind "Hello" | "PreHandshake" | "Oversize" | "FrameRate" | "HandshakeBudget" | "EventRate" | "RpcDuplicate" | "RpcRate" | "InstancePolicy" | "DecodeBudget" | "RefMismatch" | "Guard" | "Shape" | "Short" | "Replay" | "Mac" | "BadKey" | "DecoyKey" | "Decoy" | "NoConfirm" | "Malformed" | "UnknownId" | "Direction" | "Channel" | "TooManyEvents" | "Frag" | "BadControl" | "NonFinite" | "Range" | "String" | "InstanceType" | "Tripwire" | "Game" | "Ticket" | "TicketReused" | "RateBypass" | "SeqGap" | "HandlerCpu"
	@tag Security

	What a client did wrong (`Violation.Kind`, `PlayerStats.Strikes`).
]=]
export type ViolationKind =
	"Hello"
	| "PreHandshake"
	| "Oversize"
	| "FrameRate"
	| "HandshakeBudget"
	| "EventRate"
	| "RpcDuplicate"
	| "RpcRate"
	| "InstancePolicy"
	| "DecodeBudget"
	-- A failed Instance binding tag counts as Low if failures occur in three distinct
	-- seconds within 30 seconds.
	| "RefMismatch"
	| "Guard"
	| "Shape"
	| "Short"
	| "Replay"
	| "Mac"
	| "BadKey"
	| "DecoyKey"
	| "Decoy"
	| "NoConfirm"
	| "Malformed"
	| "UnknownId"
	| "Direction"
	| "Channel"
	| "TooManyEvents"
	| "Frag"
	| "BadControl"
	| "NonFinite"
	| "Range"
	| "String"
	| "InstanceType"
	| "Tripwire"
	| "Game"
	-- A forged ticket counts as High. A real ticket for another player or scope counts
	-- as Low.
	| "Ticket"
	-- A double click can reuse a spent ticket, so this report is only Info.
	| "TicketReused"
	-- The server reports Info when it refuses traffic the client's limiter should have
	-- held back.
	| "RateBypass"
	-- Sealing a reliable frame without sending it can leave a gap in the sequence. The
	-- server reports the gap as Info.
	| "SeqGap"
	-- When a player's handlers exceed their CPU budget, the server reports Info and
	-- holds later frames.
	| "HandlerCpu"
--[=[
	@within Net
	@interface Violation
	@tag Security
	.Kind ViolationKind -- Category of violation.
	.Severity Severity -- Severity assigned to this report.
	.Event string? -- The definition's full name when known; never taken from the wire.
	.Count number -- Occurrences folded into this report by the throttle.
	.Score number -- The player's score after this violation (quarantine at 32 under Policy "Quarantine").
	.Quarantined boolean -- Whether the player is quarantined.
	.Reason string? -- For Kind "Game": the reason given to [Server.Flag]. For Kind "Guard": what the guard that refused said (`return false, "stunned"`). For a "Malformed" frame whose [t.Custom] Read threw: that error. The last two are cut at 200 bytes.

	One report to [Server.OnViolation] (throttled: repeats fold into `Count`).
]=]
export type Violation = {
	read Kind: ViolationKind,
	read Severity: Severity,
	read Event: string?,
	read Count: number,
	read Score: number,
	read Quarantined: boolean,
	read Reason: string?,
}
--[=[
	@within Net
	@interface ReadyInfo
	@tag Definitions
	.StartupDropped number -- Records queued for them before the handshake that were dropped (the startup queue was full).
	.Rekeyed boolean -- True for a re-handshake, false for the first.
	.InboundLost number -- Their frames the server lost while busy (an inbound backlog overflow).
	.HandshakeSeconds number -- Elapsed handshake time in seconds.

	What [Server.OnReady] reports for a player.
]=]
export type ReadyInfo = {
	read StartupDropped: number,
	read Rekeyed: boolean,
	read InboundLost: number,
	read HandshakeSeconds: number,
}
--[=[
	@within Net
	@interface ClientReadyInfo
	@tag Definitions
	.Rekeyed boolean -- True for a re-handshake, false for the first.
	.HandshakeSeconds number -- Elapsed handshake time in seconds.

	What [Client.OnReady] reports.
]=]
export type ClientReadyInfo = {
	read Rekeyed: boolean,
	read HandshakeSeconds: number,
}
--[=[
	@within Net
	@type HandshakeFailure "Version" | "Schema" | "HelloTimeout" | "ConfirmTimeout" | "Crypto"
	@tag Definitions

	Why a player's handshake failed ([Server.OnHandshakeFailed]): "Version" (protocol), "Schema" (a define
	differs between server and client), "HelloTimeout", "ConfirmTimeout" or "Crypto".
]=]
export type HandshakeFailure = "Version" | "Schema" | "HelloTimeout" | "ConfirmTimeout" | "Crypto"
--[=[
	@within Net
	@type RejectReason "Version" | "Closing" | "Crypto"
	@tag Definitions

	Why the server refused this client ([Client.OnRejected]).
]=]
export type RejectReason = "Version" | "Closing" | "Crypto"
--[=[
	@within Net
	@type WaitReadyFailure "Version" | "Closing" | "Timeout" | "Crypto"
	@tag Definitions

	Why [Client.WaitReady] returned false.
]=]
export type WaitReadyFailure = "Version" | "Closing" | "Timeout" | "Crypto"

--[=[
	@within Net
	@interface PlayerQueues
	@tag Delivery
	.Startup number -- Records waiting for the handshake.
	.Hold number -- Records held for defines the client has not required yet.
	.PreListener number -- Client records waiting for a server listener.
	.Iter number -- Records waiting in [Net.Iter] queues.
	.BacklogBytes number -- Queued reliable bytes to this player.
	.InboundBacklog number -- Their frames buffered while the server is busy.

	Queue depths of one player (`PlayerStats.Queues`).
]=]
export type PlayerQueues = {
	read Startup: number,
	read Hold: number,
	read PreListener: number,
	read Iter: number,
	read BacklogBytes: number,
	read InboundBacklog: number,
}
--[=[
	@within Net
	@interface PlayerStats
	@tag Diagnostics
	.BytesInPerSecond number -- Bytes received per second.
	.BytesOutPerSecond number -- Bytes sent per second.
	.Score number -- Current violation score.
	.Strikes { [ViolationKind]: number } -- Violations per kind.
	.Quarantined boolean -- Whether this player's traffic is quarantined.
	.Queues PlayerQueues -- Current queue depths.
	.MemoryBytes number -- Bytes held for them across queues (their events waiting for a listener or a [Net.Iter] drain too), reassembly and stored replies (refused past `Server.MemoryCeiling`).
	.RpcInFlight number -- Outstanding calls for this player.
	.Zombies number -- Handler threads still running after their deadline.
	.SuspendedListeners number -- Listener threads of theirs that yielded and have not finished.
	.Rekeys number -- Session key changes.
	.InboundLost number -- Inbound frames lost under load.
	.StartupDroppedByDefinition { [string]: number } -- Startup-queue drops per definition.
	.Session "Joining" | "Confirming" | "Ready" | "Quarantined" | "None" -- Where their session stands: "Joining" (no Hello accepted yet), "Confirming" (the Welcome sent, not yet confirmed), "Ready", "Quarantined", or "None" (no session).
	.Hellos number -- Hellos their client has sent, and why the last refused one was refused ("Version", "Cooldown", "Crypto, Blake3", ...; nil if none was).
	.LastRefusal string? -- Reason for the most recent rejected Hello, if any.

	One player's counters ([Server.StatsFor]).
]=]
export type PlayerStats = {
	read BytesInPerSecond: number,
	read BytesOutPerSecond: number,
	read Score: number,
	read Strikes: { [ViolationKind]: number },
	read Quarantined: boolean,
	read Queues: PlayerQueues,
	read MemoryBytes: number,
	read RpcInFlight: number,
	read Zombies: number,
	read SuspendedListeners: number,
	read Rekeys: number,
	read InboundLost: number,
	read StartupDroppedByDefinition: { [string]: number },
	read Session: "Joining" | "Confirming" | "Ready" | "Quarantined" | "None",
	read Hellos: number,
	read LastRefusal: string?,
}
--[=[
	@within Net
	@interface DroppedStats
	@tag Diagnostics
	.Rate number -- A rate limit refused it (either side), or the sender is quarantined.
	.Invalid number -- Invalid data: a send under OnInvalid "Drop", or an impossible value or Instance policy from a client.
	.Guard number -- A guard or middleware refused it.
	.Shed number -- Shed under load: Priority "Low" past its age, no datagram room, a dropped backlog, a call answered "Busy".
	.Late number -- An older "Latest" record, or one encoded under the previous key during a re-key.
	.InstanceMissing number -- An Instance argument that does not exist on the receiver.
	.InstanceGone number -- An Instance destroyed before delivery.
	.RefMismatch number -- An Instance of the wrong class or binding.
	.EnumSkew number -- An EnumItem the receiver does not know (an engine version race; never a strike).
	.PreListener number -- The queue for records that arrive before a listener exists overflowed.
	.Iter number -- A [Net.Iter] queue overflowed.
	.Held number -- The hold queue (records for a define the client has not required yet) overflowed.
	.HoldExpired number -- Held for 30 s: the client never required the define, or the server never granted it.
	.NotGranted number -- A define that player is not granted (Audience "Granted": never granted, or revoked).
	.Suspended number -- The player has too many yielding listener threads (64).
	.Startup number -- The startup queue overflowed, an unreliable send before ready, or a rejected client.
	.Ticket number -- A [t.Ticket] that did not redeem (forged, used up, expired or voided).

	Records of one definition dropped, by reason (`DefinitionStats.Dropped`).
]=]
export type DroppedStats = {
	read Rate: number,
	read Invalid: number,
	read Guard: number,
	read Shed: number,
	read Late: number,
	read InstanceMissing: number,
	read InstanceGone: number,
	read RefMismatch: number,
	read EnumSkew: number,
	read PreListener: number,
	read Iter: number,
	read Held: number,
	read HoldExpired: number,
	read NotGranted: number,
	read Suspended: number,
	read Startup: number,
	read Ticket: number,
}
--[=[
	@within Net
	@interface RpcStats
	@tag Diagnostics
	.Ok number -- Successful responses.
	.Err number -- Failed calls.
	.Timeout number -- Calls whose deadline expired.
	.Busy number -- Calls refused at capacity.
	.Rejected number -- Requests refused by a check.
	.NoHandler number -- Calls that found no handler.
	.Disconnected number -- Calls interrupted by a disconnect.

	Call outcomes of one definition (`DefinitionStats.Rpc`).
]=]
export type RpcStats = {
	read Ok: number,
	read Err: number,
	read Timeout: number,
	read Busy: number,
	read Rejected: number,
	read NoHandler: number,
	read Disconnected: number,
}
--[=[
	@within Net
	@interface DefinitionStats
	@tag Diagnostics
	.Sent number -- Records queued for sending, including any later counted as Dropped.
	.Received number -- Records received for this definition.
	.BytesOut number -- Bytes sent, with the values of a call's answers.
	.BytesIn number -- Bytes received, with the values of a call's answers.
	.Dropped DroppedStats -- Drop counts grouped by cause.
	.DroppedByReason { [string]: number } -- The same drops by their exact reason, as [Debug.Why] names them (`Dropped` sums them into classes).
	.Rpc RpcStats -- Call outcomes for this definition.

	One definition's counters (`NetStats.Definitions["Combat.Hit"]`).
]=]
export type DefinitionStats = {
	read Sent: number,
	read Received: number,
	read BytesOut: number,
	read BytesIn: number,
	read Dropped: DroppedStats,
	read DroppedByReason: { [string]: number },
	read Rpc: RpcStats,
}
--[=[
	@within Net
	@interface FrameStats
	@tag Diagnostics
	.FlushP50 number -- 50th percentile of flush time in milliseconds.
	.FlushP95 number -- 95th percentile of flush time in milliseconds.
	.FlushP99 number -- 99th percentile of flush time in milliseconds.
	.DecodeP50 number -- 50th percentile of decode time in milliseconds.
	.DecodeP95 number -- 95th percentile of decode time in milliseconds.
	.GcP99 number -- 99th percentile of garbage collection in KB.

	Timing percentiles of recent frames: flush and decode in milliseconds, GC in KB.
]=]
export type FrameStats = {
	read FlushP50: number,
	read FlushP95: number,
	read FlushP99: number,
	read DecodeP50: number,
	read DecodeP95: number,
	read GcP99: number,
}
--[=[
	@within Net
	@interface LaneStats
	@tag Diagnostics
	.FramesIn number -- Frames received.
	.FramesOut number -- Frames sent.
	.BytesIn number -- Bytes received.
	.BytesOut number -- Bytes sent.

	Traffic of one lane: "H" handshake, "R" reliable, "B" broadcast, "U" unreliable, "V" unreliable broadcast.
]=]
export type LaneStats = { read FramesIn: number, read FramesOut: number, read BytesIn: number, read BytesOut: number }
--[=[
	@within Net
	@interface LaneCounts
	@tag Diagnostics
	.H number -- Handshake lane.
	.R number -- Reliable lane.
	.B number -- Reliable broadcast lane.
	.U number -- Unreliable lane.
	.V number -- Unreliable broadcast lane.

	One counter per lane.
]=]
export type LaneCounts = { read H: number, read R: number, read B: number, read U: number, read V: number }
--[=[
	@within Net
	@interface DecodeFailureCounts
	@tag Diagnostics
	.Structural number -- Malformed wire data.
	.Budget number -- Decoder budget violations.
	.Value number -- Values outside the schema.
	.Race number -- Failures involving a reference or value that changed in transit.
	.Policy number -- Records refused by policy.

	Decode failures by class.
]=]
export type DecodeFailureCounts = {
	read Structural: number,
	read Budget: number,
	read Value: number,
	read Race: number,
	read Policy: number,
}
--[=[
	@within Net
	@interface TicketCounts
	@tag Diagnostics
	.Issued number -- Tickets issued by the server.
	.Redeemed number -- Successful ticket redemptions.
	.Invalid number -- Invalid ticket presentations.
	.Reused number -- Presentations of tickets whose uses are exhausted.
	.Expired number -- Tickets recorded as expired.
	.Evicted number -- Tickets evicted from storage.

	[t.Ticket] outcomes.
]=]
export type TicketCounts = {
	read Issued: number,
	read Redeemed: number,
	read Invalid: number,
	read Reused: number,
	read Expired: number,
	read Evicted: number,
}
--[=[
	@within Net
	@interface SignalCounts
	@tag Diagnostics
	.RateBypass number -- Reports of traffic exceeding the client limiter.
	.SeqGap number -- Reports of gaps in reliable sequence numbers.
	.HandlerCpu number -- Reports of per-player handler CPU overruns.

	Info suspicion signals raised.
]=]
export type SignalCounts = { read RateBypass: number, read SeqGap: number, read HandlerCpu: number }
--[=[
	@within Net
	@interface ShieldCounts
	@tag Diagnostics
	.Engaged number -- Times the server-wide CPU limit engaged.
	.Deferred number -- Frames deferred under load.
	.Shed number -- Datagrams dropped under load.

	The server-wide breaker (`Server.ShieldCpu`): times it engaged, frames deferred, datagrams shed.
]=]
export type ShieldCounts = { read Engaged: number, read Deferred: number, read Shed: number }
--[=[
	@within Net
	@interface ResyncCounts
	@tag Diagnostics
	.Sent number -- Re-handshakes requested by the client.
	.Honoured number -- Requests accepted by the server.
	.Throttled number -- Requests rate-limited by the server.

	Re-handshakes a client asked for when a server-to-client reliable lane stopped opening: `Sent` on the
	client, `Honoured` (free, at most one per player per 60 s with the server's own REHELLOs) and `Throttled`
	on the server.
]=]
export type ResyncCounts = { read Sent: number, read Honoured: number, read Throttled: number }
--[=[
	@within Net
	@interface SecurityStats
	@tag Diagnostics
	.FramesIn number -- Frames received.
	.GateDrops LaneCounts -- Frames dropped by the receive gate, by lane.
	.InboundDeferred number -- Inbound frames held for later processing.
	.InboundLost number -- Inbound frames discarded under load.
	.Replays number -- Replay attempts detected.
	.MacFailures LaneCounts -- Authentication failures by lane.
	.DecodeFailures DecodeFailureCounts -- Decoder failures by category.
	.Quarantines number -- Players placed in quarantine.
	.X25519Ops number -- X25519 operations performed.
	.HelloShed number -- Hello messages shed under load.
	.HelloCooldown number -- Hello messages refused during cooldown.
	.HelloTimeouts number -- Players with no accepted Hello `HelloTimeout` seconds after joining.
	.HelloLate number -- Those of them that became ready afterwards (a slow load, not a failure).
	.ConfirmTimeouts number -- Players who did not confirm the Welcome `ConfirmTimeout` seconds after it was sent.
	.WelcomeResent number -- Welcome messages sent again.
	.StartupOverflow number -- Startup queue overflows.
	.HoldOverflow number -- Hold queue overflows.
	.HoldExpired number -- Held records that expired.
	.PreReadyDrops number -- Records dropped before readiness.
	.StaleEpoch number -- Records rejected under an old key epoch.
	.RehandshakeDropped number -- Records dropped during re-handshake.
	.RpcBusy number -- Calls refused at capacity.
	.RpcTimeouts number -- Calls whose deadlines expired.
	.RpcRejected number -- Rejected requests.
	.LowShed number -- Low-priority records shed.
	.DgramShed number -- Datagrams shed.
	.BcastShed number -- Broadcasts shed.
	.FragAbandoned number -- Abandoned fragment assemblies.
	.MemoryCeilingHits number -- Times a player's memory ceiling was reached.
	.CryptoSelfTestFailed number -- Failed client crypto self-tests (or missing required Blake3 support).
	.MacKernelSwitch number -- Client: the MAC kernel was switched after a canary or Welcome check.
	.DecoyKeys number -- Client frames whose tag verified under the decoy key (struck "DecoyKey").
	.Decoys number -- Client records of a decoy member (struck "Decoy").
	.Tickets TicketCounts -- Ticket issuance and redemption counters.
	.Signals SignalCounts -- Suspicion signals by kind.
	.Shield ShieldCounts -- Server-wide overload counters.
	.Resync ResyncCounts -- Client-requested re-handshake counters.

	Security counters of a runtime (`NetStats.Security`), totals since it started.
]=]
export type SecurityStats = {
	read FramesIn: number,
	read GateDrops: LaneCounts,
	read InboundDeferred: number,
	read InboundLost: number,
	read Replays: number,
	read MacFailures: LaneCounts,
	read DecodeFailures: DecodeFailureCounts,
	read Quarantines: number,
	read X25519Ops: number,
	read HelloShed: number,
	read HelloCooldown: number,
	read HelloTimeouts: number,
	read HelloLate: number,
	read ConfirmTimeouts: number,
	read WelcomeResent: number,
	read StartupOverflow: number,
	read HoldOverflow: number,
	read HoldExpired: number,
	read PreReadyDrops: number,
	read StaleEpoch: number,
	read RehandshakeDropped: number,
	read RpcBusy: number,
	read RpcTimeouts: number,
	read RpcRejected: number,
	read LowShed: number,
	read DgramShed: number,
	read BcastShed: number,
	read FragAbandoned: number,
	read MemoryCeilingHits: number,
	read CryptoSelfTestFailed: number,
	read MacKernelSwitch: number,
	read DecoyKeys: number,
	read Decoys: number,
	read Tickets: TicketCounts,
	read Signals: SignalCounts,
	read Shield: ShieldCounts,
	read Resync: ResyncCounts,
}
--[=[
	@within Net
	@interface PhaseStats
	@tag Diagnostics
	.Idle number -- Heartbeats with nothing to send.
	.Wait number -- Heartbeats that kept what was queued for a later Heartbeat.
	.Flush number -- Heartbeats that flushed for a server frame, timed to reach it: one at most per server frame.
	.Late number -- Heartbeats that flushed what had waited for a server frame they came too late to reach (after a long client frame).
	.Probe number -- Heartbeats that sent one more frame for a server frame that had its flush, later than it, to find how late a frame may leave.
	.Second number -- Heartbeats that sent what was fired since in one more frame for a server frame that had its flush, while the client's copy of `Limits.RelFps` was within one frame of full.
	.Sparse number -- Heartbeats left to the timer because the stream is not steady, and frames that a quiet client sent between two Heartbeats, each in place of an Idle.
	.Stale number -- Heartbeats left to the timer without a usable estimate: before the first answer, 2.5 seconds after the last, or while the client runs under about 66 frames a second (until it counts as Slow).
	.Slow number -- Heartbeats left to the timer, idle or not: once the client has run under about 66 frames a second for 64 Heartbeats in a row, at `Limits.FlushHz` other than 60, or before the session is ready.
	.Asks number -- Frames that asked the server when they arrived, counted as they left.
	.Answers number -- The server's answers that gave a timing sample.
	.Misses number -- Frames the answers show reaching the server a server frame late, as the estimate counts them.
	.AimMs number? -- The estimate's lead: how long before the server's receive step a flush aims to leave, in milliseconds. Nil until the first sample since the session's last re-key.
	.LoMs number? -- The lead at or under which, by the estimate, a frame misses that step, in milliseconds; it can be negative. Nil with AimMs.

	What a client's `ClientFlush = "Phase"` decided, totals since the runtime started. They count while the server has told the client that it may ask: from its first word after the handshake, and again from the first after each re-key. Each such Heartbeat counts once, by its decision, in Idle, Wait, Flush, Late, Probe, Second, Sparse, Stale or Slow; a decision to send can end with no frame sent, or several. AimMs and LoMs are the estimate as its last sample left it.
]=]
export type PhaseStats = {
	read Idle: number,
	read Wait: number,
	read Flush: number,
	read Late: number,
	read Probe: number,
	read Second: number,
	read Sparse: number,
	read Stale: number,
	read Slow: number,
	read Asks: number,
	read Answers: number,
	read Misses: number,
	read AimMs: number?,
	read LoMs: number?,
}
--[=[
	@within Net
	@interface NetStats
	@tag Diagnostics
	.Realm Realm -- Realm that produced the snapshot.
	.Kernel "Blake3" | "Blake3All" | "Poly1305" | "None" -- The MAC suite of this runtime's signed frames: "Blake3" (the hybrid suite: EncodingService Blake3 tags broadcasts and large frames, Poly1305 the rest), "Blake3All" (Profile.Mac "Blake3": EncodingService Blake3 tags every frame), "Poly1305" (every frame: Profile.Mac "Poly1305", or the server's Blake3 is unavailable) or "None" (Mode Off). A server reads "Poly1305" until it starts (Blake3 is probed at start), a client "None" until its handshake completes. It names the suite: under Profile.ServerToClient "Unsigned" (the default) only client-to-server frames carry a tag.
	.Definitions { [string]: DefinitionStats } -- Per definition, by full name ("Combat.Hit").
	.Frames FrameStats -- Frame timing and garbage collection percentiles.
	.Security SecurityStats -- Runtime security counters.
	.Lanes { [string]: LaneStats } -- Per lane ("H", "R", "B", "U", "V").
	.Phase PhaseStats? -- What the client's phase flush decided (`Server.ClientFlush`); nil on the server.

	A snapshot of a runtime's counters (`Net.Stats()`).
]=]
export type NetStats = {
	read Realm: Realm,
	read Kernel: "Blake3" | "Blake3All" | "Poly1305" | "None",
	read Definitions: { [string]: DefinitionStats },
	read Frames: FrameStats,
	read Security: SecurityStats,
	read Lanes: { [string]: LaneStats },
	read Phase: PhaseStats?,
}

--[=[
	@within Net
	@interface UseContext
	@tag Definitions
	.Event string -- The definition's full name.
	.Direction "In" | "Out" -- Whether this record is incoming or outgoing.
	.Player Player? -- On the server: the sender (In) or the target (Out; nil for a broadcast). Nil on the client.
	.Bytes number -- The record's encoded size.

	What middleware sees about one record.
]=]
export type UseContext = {
	read Event: string,
	read Direction: "In" | "Out",
	read Player: Player?,
	read Bytes: number,
}
--[=[
	@within Net
	@interface Middleware
	@tag Definitions
	.Name string -- Shown in errors and logs.
	.Inbound ((context: UseContext, data: unknown) -> ...boolean?)? -- Hook called for incoming records.
	.Outbound ((context: UseContext, data: unknown) -> ...boolean?)? -- Hook called for outgoing records.

	Observe-and-veto hooks ([Net.Use]) for events, and for the call requests a side receives; they do not see
	`Net.Value` updates, the calls a side makes or answers. Return false to drop the record; any other result
	lets it through. They cannot rewrite values, and the context is reused (valid during the call only).
	Inbound runs after validation and tickets, before guards and listeners. A hook must not yield: in an
	inbound hook a yield is its error, raised at the yield and logged, and the record goes on.
]=]
export type Middleware = {
	read Name: string,
	read Inbound: ((context: UseContext, data: unknown) -> ...boolean?)?,
	read Outbound: ((context: UseContext, data: unknown) -> ...boolean?)?,
}

--[=[
	@within Net
	@type LogLevel "Info" | "Warn" | "Error"
	@tag Diagnostics

	Severity of a log entry.
]=]
export type LogLevel = "Info" | "Warn" | "Error"
--[=[
	@within Net
	@type LogCode "SANDBOXED_REMOTE" | "SECOND_COPY" | "ACTOR_BRIDGE_MISSING" | "ACTOR_BRIDGE_REFUSED" | "ACTOR_BRIDGE_HOOKS" | "NO_BOOT" | "OWNER_DESTROYED" | "INCOMPLETE_REPLICATION" | "HANDSHAKE_TIMEOUT" | "SCHEMA_MISMATCH" | "DEFINE_NOT_REGISTERED" | "DEFINE_NOT_REQUIRED_BY_CLIENT" | "DEFINE_AUDIENCE_UNKNOWN" | "DEFINE_BUDGET" | "DEFINE_DEFAULT_MAX" | "DEFINE_ADVISORY" | "RATE_DROPPED_LOCAL" | "SEND_INVALID" | "HOT_POOL_EXHAUSTED" | "BACKLOG" | "BROADCAST_OVER_BUDGET" | "FANOUT_USE_FIREALL" | "FIREALL_UNICAST_RATE" | "INBOUND_OVERFLOW" | "FLUSH_ERROR" | "NATIVE_UNAVAILABLE" | "OFF_MODE_PUBLISHED" | "LISTENER_ERROR" | "HANDLER_ERROR" | "GUARD_NOT_BOOLEAN" | "STARTUP_OVERFLOW" | "PRELISTENER_OVERFLOW" | "RESIMULATION_DROP" | "TYPES_STALE" | "DEBUG_HOOK_ERROR" | "VIOLATION" | "CRYPTO_UNAVAILABLE" | "BLAKE3_UNAVAILABLE" | "TICKET_CAP" | "TICKET_FOREIGN" | "SHIELD_ON" | "SHIELD_OFF" | "HANDLER_CPU" | "ATTACK_SURFACE" | "LISTENERS_PILE_UP"
	@tag Diagnostics

	The stable code of a log record (`LogRecord.Code`); the diagnostics guide lists what each means.
]=]
export type LogCode =
	"SANDBOXED_REMOTE"
	| "SECOND_COPY"
	| "ACTOR_BRIDGE_MISSING"
	| "ACTOR_BRIDGE_REFUSED"
	| "ACTOR_BRIDGE_HOOKS"
	| "NO_BOOT"
	| "OWNER_DESTROYED"
	| "INCOMPLETE_REPLICATION"
	| "HANDSHAKE_TIMEOUT"
	| "SCHEMA_MISMATCH"
	| "DEFINE_NOT_REGISTERED"
	| "DEFINE_NOT_REQUIRED_BY_CLIENT"
	| "DEFINE_AUDIENCE_UNKNOWN"
	| "DEFINE_BUDGET"
	| "DEFINE_DEFAULT_MAX"
	| "DEFINE_ADVISORY"
	| "RATE_DROPPED_LOCAL"
	| "SEND_INVALID"
	| "HOT_POOL_EXHAUSTED"
	| "BACKLOG"
	| "BROADCAST_OVER_BUDGET"
	| "FANOUT_USE_FIREALL"
	| "FIREALL_UNICAST_RATE"
	| "INBOUND_OVERFLOW"
	| "FLUSH_ERROR"
	| "NATIVE_UNAVAILABLE"
	| "OFF_MODE_PUBLISHED"
	| "LISTENER_ERROR"
	| "HANDLER_ERROR"
	| "GUARD_NOT_BOOLEAN"
	| "STARTUP_OVERFLOW"
	| "PRELISTENER_OVERFLOW"
	| "RESIMULATION_DROP"
	| "TYPES_STALE"
	| "DEBUG_HOOK_ERROR"
	| "VIOLATION"
	| "CRYPTO_UNAVAILABLE"
	| "BLAKE3_UNAVAILABLE"
	| "TICKET_CAP"
	| "TICKET_FOREIGN"
	| "SHIELD_ON"
	| "SHIELD_OFF"
	| "HANDLER_CPU"
	| "ATTACK_SURFACE"
	| "LISTENERS_PILE_UP"
--[=[
	@within Net
	@interface LogRecord
	@tag Diagnostics
	.Code LogCode -- Stable identifier for this diagnostic.
	.Level LogLevel -- Severity of the log entry.
	.Message string -- Human-readable diagnostic.
	.Event string? -- The definition's full name, when the record concerns one.
	.Player Player? -- Related player, if available.
	.Realm Realm? -- Runtime that emitted the message, if known.
	.At number -- When it was logged (the runtime's clock, seconds).

	One log line ([Net.OnLog]).
]=]
export type LogRecord = {
	read Code: LogCode,
	read Level: LogLevel,
	read Message: string,
	read Event: string?,
	read Player: Player?,
	read Realm: Realm?,
	read At: number,
}

--[=[
	@within Net
	@type SecurityMode "Integrity" | "Off"
	@tag Security

	Integrity signs client-to-server frames and optionally server-to-client frames. A published server
	requires Profile.AllowOffLive to accept unsigned mode.
]=]
export type SecurityMode = "Integrity" | "Off"
--[=[
	@within Net
	@interface Limits
	@tag Setup
	.RelFps number? -- Reliable frames per second a client may send (default 60); `FlushHz` above 60 needs at least as many. Above 60 a fast client's steady stream may send a second frame per server frame (`ClientFlush = "Phase"`): its events wait less, for more signed frames.
	.RelFpsBurst number? -- Default 300 (a 5 s hitch at 60 Hz).
	.RelBps number? -- Reliable bytes per second (default 32,768).
	.RelBpsBurst number? -- Reliable inbound burst allowance in bytes.
	.UnrelFps number? -- Unreliable frames per second (default 60).
	.UnrelFpsBurst number? -- Unreliable inbound burst allowance in frames.
	.UnrelBps number? -- Unreliable bytes per second (default 16,384).
	.UnrelBpsBurst number? -- Unreliable inbound burst allowance in bytes.
	.MaxRelFrame number? -- Largest client reliable frame (default 16,384); bigger records are fragmented.
	.MaxUnrel number? -- Largest datagram frame (default 960).
	.EventsPerFrame number? -- Records in one client frame (1 to 256, default 256): events, calls, replies, cancels, fragments (a PHASE_ASK first in the frame aside); more is structural.
	.EventsPerSecond number? -- The global event bucket, charged each event's Cost (default 600 per second).
	.EventsBurst number? -- Global event bucket capacity in cost units.
	.HeapPerSecond number? -- Retained-heap allocation per player per second (default 1 MB).
	.HeapBurst number? -- Burst allowance for retained heap in bytes.
	.RpcInFlightTotal number? -- Calls in flight per player across every function (default 16).
	.FlushHz number? -- The client flush rate the server expects (default 60; up to 240 when RelFps and UnrelFps are at least as high and UnrelBps is at least FlushHz x 64 / 0.9).

	Per-player inbound limits (`Server.Limits`). Fixed once the first player handshakes.
]=]
export type Limits = {
	read RelFps: number?,
	read RelFpsBurst: number?,
	read RelBps: number?,
	read RelBpsBurst: number?,
	read UnrelFps: number?,
	read UnrelFpsBurst: number?,
	read UnrelBps: number?,
	read UnrelBpsBurst: number?,
	read MaxRelFrame: number?,
	read MaxUnrel: number?,
	read EventsPerFrame: number?,
	read EventsPerSecond: number?,
	read EventsBurst: number?,
	read HeapPerSecond: number?,
	read HeapBurst: number?,
	read RpcInFlightTotal: number?,
	read FlushHz: number?,
}
--[=[
	@within Net
	@interface Config
	@tag Setup
	.Profile { Mode: SecurityMode?, TagBytes: number?, SaltIds: boolean?, Mac: ("Hybrid" | "Poly1305" | "Blake3")?, AllowOffLive: boolean?, ServerToClient: ("Signed" | "Unsigned")?, }? -- Handshake and frame authentication settings.
	.Server { Policy: ("Report" | "Quarantine" | "Kick")?, KickMessage: string?, GuardStrike: ("None" | "Low")?, ClientFlush: ("Timer" | "Phase")?, Limits: Limits?, OutboundBytesPerSecond: number?, OutboundBurst: number?, BacklogSoft: number?, BacklogHard: number?, MemoryCeiling: number?, LowMaxAge: number?, HelloTimeout: number?, ConfirmTimeout: number?, KickOnTimeout: boolean?, RotateEvery: number?, PlayerPosition: ((player: Player) -> Vector3?)?, MaxRewind: number?, HandlerCpu: CpuBudget?, ShieldCpu: number?, }? -- Per-player limits, queue budgets and violation handling.
	.Client { KeyExchange: ("X25519" | "ServerRandom")?, }? -- Client key-exchange settings.
	.Debug { ProfileDetail: boolean?, SizeTable: boolean?, }? -- Live, Studio only.

	Server-authoritative configuration: a `ServerScriptService.SignetConfig` ModuleScript returns one (applied
	before the first handshake), and [Net.Configure] changes the keys marked live. See
	[Configuration](../configuration.md) and [Limits and defaults](../reference/limits-and-defaults.md).
]=]
export type Config = {
	read Profile: {
		read Mode: SecurityMode?,
		read TagBytes: number?,
		read SaltIds: boolean?,
		read Mac: ("Hybrid" | "Poly1305" | "Blake3")?,
		read AllowOffLive: boolean?,
		read ServerToClient: ("Signed" | "Unsigned")?,
	}?,
	read Server: {
		read Policy: ("Report" | "Quarantine" | "Kick")?,
		read KickMessage: string?,
		read GuardStrike: ("None" | "Low")?,
		read ClientFlush: ("Timer" | "Phase")?,
		read Limits: Limits?,
		read OutboundBytesPerSecond: number?,
		read OutboundBurst: number?,
		read BacklogSoft: number?,
		read BacklogHard: number?,
		read MemoryCeiling: number?,
		read LowMaxAge: number?,
		read HelloTimeout: number?,
		read ConfirmTimeout: number?,
		read KickOnTimeout: boolean?,
		read RotateEvery: number?,
		read PlayerPosition: ((player: Player) -> Vector3?)?,
		read MaxRewind: number?,
		read HandlerCpu: CpuBudget?,
		read ShieldCpu: number?,
	}?,
	read Client: {
		read KeyExchange: ("X25519" | "ServerRandom")?,
	}?,
	read Debug: {
		read ProfileDetail: boolean?,
		read SizeTable: boolean?,
	}?,
}

--[=[
	@within Net
	@interface ServerApi
	@tag Setup
	.OnReady (callback: (player: Player, info: ReadyInfo) -> ()) -> Connection -- See [Server.OnReady].
	.IsReady (player: Player) -> boolean -- See [Server.IsReady].
	.WaitReady (player: Player, timeout: number?) -> boolean -- See [Server.WaitReady].
	.OnHandshakeFailed (callback: (player: Player, reason: HandshakeFailure, detail: string?) -> ()) -> Connection -- See [Server.OnHandshakeFailed].
	.OnViolation (callback: (player: Player, violation: Violation) -> ()) -> Connection -- See [Server.OnViolation].
	.Flag (player: Player, reason: string, severity: Severity) -> () -- See [Server.Flag].
	.Score (player: Player) -> number -- See [Server.Score].
	.IsQuarantined (player: Player) -> boolean -- See [Server.IsQuarantined].
	.Unquarantine (player: Player) -> () -- See [Server.Unquarantine].
	.Grant (player: Player, define: string) -> () -- See [Server.Grant].
	.Revoke (player: Player, define: string) -> () -- See [Server.Revoke].
	.MarkDecoy (path: string) -> () -- See [Server.MarkDecoy].
	.OnBacklog (callback: (player: Player, bytes: number) -> ()) -> Connection -- See [Server.OnBacklog].
	.OnResyncNeeded (callback: (player: Player) -> ()) -> Connection -- See [Server.OnResyncNeeded].
	.SetBudget (player: Player, bytesPerSecond: number) -> () -- See [Server.SetBudget].
	.StatsFor (player: Player) -> PlayerStats -- See [Server.StatsFor].
	.RotateGroupKey () -> () -- See [Server.RotateGroupKey].
	.Issue <D>(player: Player, scope: string, data: D?, options: TicketOptions?) -> Ticket<D> -- See [Server.Issue].
	.Void (ticket: Ticket<any>) -> boolean -- See [Server.Void].
	.TicketData <D>(ticket: Ticket<D>) -> D? -- See [Server.TicketData].

	[Net.Server]: the server's lifecycle, security and ticket API. Calling it on a client raises.
]=]
export type ServerApi = {
	read OnReady: (callback: (player: Player, info: ReadyInfo) -> ()) -> Connection,
	read IsReady: (player: Player) -> boolean,
	read WaitReady: (player: Player, timeout: number?) -> boolean,
	read OnHandshakeFailed: (
		callback: (player: Player, reason: HandshakeFailure, detail: string?) -> ()
	) -> Connection,
	read OnViolation: (callback: (player: Player, violation: Violation) -> ()) -> Connection,
	read Flag: (player: Player, reason: string, severity: Severity) -> (),
	read Score: (player: Player) -> number,
	read IsQuarantined: (player: Player) -> boolean,
	read Unquarantine: (player: Player) -> (),
	read Grant: (player: Player, define: string) -> (),
	read Revoke: (player: Player, define: string) -> (),
	read MarkDecoy: (path: string) -> (),
	read OnBacklog: (callback: (player: Player, bytes: number) -> ()) -> Connection,
	read OnResyncNeeded: (callback: (player: Player) -> ()) -> Connection,
	read SetBudget: (player: Player, bytesPerSecond: number) -> (),
	read StatsFor: (player: Player) -> PlayerStats,
	read RotateGroupKey: () -> (),
	read Issue: <D>(player: Player, scope: string, data: D?, options: TicketOptions?) -> Ticket<D>,
	read Void: (ticket: Ticket<any>) -> boolean,
	read TicketData: <D>(ticket: Ticket<D>) -> D?,
}
--[=[
	@within Net
	@interface ClientApi
	@tag Setup
	.OnReady (callback: (info: ClientReadyInfo) -> ()) -> Connection -- See [Client.OnReady].
	.IsReady () -> boolean -- See [Client.IsReady].
	.WaitReady (timeout: number?) -> (boolean, WaitReadyFailure?) -- See [Client.WaitReady].
	.OnRejected (callback: (reason: RejectReason) -> ()) -> Connection -- See [Client.OnRejected].
	.OnQuarantined (callback: () -> ()) -> Connection -- See [Client.OnQuarantined].

	[Net.Client]: the client's lifecycle API. Calling it on the server raises.
]=]
export type ClientApi = {
	read OnReady: (callback: (info: ClientReadyInfo) -> ()) -> Connection,
	read IsReady: () -> boolean,
	read WaitReady: (timeout: number?) -> (boolean, WaitReadyFailure?),
	read OnRejected: (callback: (reason: RejectReason) -> ()) -> Connection,
	read OnQuarantined: (callback: () -> ()) -> Connection,
}
--[=[
	@within Net
	@type AuditStaticKind "OpenInstance" | "EconomyNotIdempotent" | "AllowUnknown" | "AllowCustom" | "DefaultMax"
	@tag Diagnostics

	Findings visible in a definition before the server starts. See [Debug.Audit].
]=]
export type AuditStaticKind = "OpenInstance" | "EconomyNotIdempotent" | "AllowUnknown" | "AllowCustom" | "DefaultMax"
--[=[
	@within Net
	@type AuditKind AuditStaticKind | "NoGuard" | "NoListener" | "PolicyReport" | "ModeOff"
	@tag Diagnostics

	Plus what the running server shows: a client-reachable member with data but no Guard and no `Validated`
	(an inbound [Net.Use] hook does not count); one nobody handles; `Server.Policy` "Report" or `Profile.Mode`
	"Off" in a published place.
]=]
export type AuditKind = AuditStaticKind | "NoGuard" | "NoListener" | "PolicyReport" | "ModeOff"
--[=[
	@within Net
	@type AuditFinding { Member: string, Kind: AuditKind, Field: string?, Rule: string, Fix: string }
	@tag Diagnostics

	One [Debug.Audit] finding: `Member` is the definition ("Shop.Buy", or the config key), `Field` the payload
	field when one is to blame, `Rule` the guide section, `Fix` what to change.
]=]
export type AuditFinding = { Member: string, Kind: AuditKind, Field: string?, Rule: string, Fix: string }
--[=[
	@within Net
	@type DebugApi Debug
	@tag Diagnostics

	The diagnostics on [Net.Debug].
]=]

--[=[
	@class Debug

	[Net.Debug]: diagnostics. [Debug.Why] works everywhere, also on a live server; [Debug.Trace] and [Debug.Audit] do
	nothing outside Studio.
]=]
export type DebugApi = {
	--[=[
		@within Debug
		@function Why
		@tag Diagnostics
		@param path string
		@param player Player? -- Server only: what was dropped for this player, instead of the last 32 drops of anybody.
		@return string

		Explains why events of a definition ("Shop.Buy") were dropped, with a suggested fix per reason: prints the text and
		returns it. A player's counts go back to when they joined. A client explains what it dropped itself.
	]=]
	Why: (path: string, player: Player?) -> string,
	--[=[
		@within Debug
		@function Trace
		@tag Diagnostics
		@param pattern string
		@return Connection

		Prints decoded records whose full name matches the pattern ("Combat.*") until disconnected.
	]=]
	Trace: (pattern: string) -> Connection,
	--[=[
		@within Debug
		@function Audit
		@tag Diagnostics
		@server
		@return { AuditFinding }

		Server, Studio: what clients can reach that no server check covers (`{}` on a client and outside Studio).
		It reads the definitions and what the game attached, and changes nothing.
	]=]
	Audit: () -> { AuditFinding },
}

--[=[
	@within Net
	@interface RealmApi
	@tag Setup
	.Server ServerApi -- Server operations bound to this runtime.
	.Client ClientApi -- Client operations bound to this runtime.
	.Debug DebugApi -- [Net.Debug] bound to this runtime (inert outside Studio, like Net.Debug).

	What `Net` does on one runtime. `Net` itself has it, and so has the `Net` of a simulated runtime (`sim.ServerNet`,
	`sim.ClientNet(player)`).
]=]
export type RealmApi = {
	read Server: ServerApi,
	read Client: ClientApi,
	read Debug: DebugApi,
	--- Installs a named middleware hook and returns its connection.
	read Use: (middleware: Middleware) -> Connection,
	--- Applies runtime configuration settings.
	read Configure: (config: Config) -> (),
	--- Returns a snapshot of traffic, timing and security counters.
	read Stats: () -> NetStats,
	--- Sends queued records before the next Heartbeat.
	read Flush: () -> (),
	--- Returns server time in seconds.
	read Now: () -> number,
	--- Returns the measured round-trip time in seconds.
	read Ping: (player: Player?) -> number,
	--- Returns the server's group for this name.
	read Group: (name: string) -> Group,
	--- Selects players within a radius in studs for filtered sends.
	read Near: (origin: Vector3, radius: number, exclude: Player?) -> (player: Player) -> boolean,
}

--[=[
	@within Net
	@interface CustomCodec<T>
	@tag Definitions
	.Id string -- A stable name; part of the define hash.
	.MinSize number -- Smallest encoded size in bytes.
	.MaxSize number -- Largest encoded size in bytes.
	.Write (b: buffer, offset: number, value: T) -> number -- Writes `value` at `offset`; returns the bytes written (MinSize..MaxSize).
	.Read (b: buffer, offset: number, available: number) -> (T, number) -- Reads a value at `offset` with `available` bytes left; returns (value, bytes read). It runs on received bytes, so it must not trust them.
	.Validate ((value: T) -> boolean)? -- Checks a decoded value; false refuses the record.

	A hand-written codec ([t.Custom]): your own bytes, bounded by MinSize and MaxSize.
]=]
export type CustomCodec<T> = {
	read Id: string,
	read MinSize: number,
	read MaxSize: number,
	read Write: (b: buffer, offset: number, value: T) -> number,
	read Read: (b: buffer, offset: number, available: number) -> (T, number),
	read Validate: ((value: T) -> boolean)?,
}
--[=[
	@within Net
	@interface CFrameOptions
	@tag Definitions
	.Rotation ("Auto" | "Aligned" | "Quat" | "Exact")? -- "Auto" (default: 1 B for axis-aligned rotations, else 7 B), "Aligned" (1 B; the sender raises on any other rotation), "Quat" (smallest-three quaternion, `Bits` per component), "Exact" (12 x f32, 48 B in all; near a rotation: each row's squared length within 0.1 of 1, each pair's dot product within 0.1 of 0, no reflection; a small scale or shear passes).
	.Position Codec<number>? -- The codec of each position component (default t.F32, 12 B).
	.Bits number? -- Bits per quaternion component for "Quat" (default 15: 6 B, at most 0.009 degrees off).

	Options of [t.CFrame].
]=]
export type CFrameOptions = {
	read Rotation: ("Auto" | "Aligned" | "Quat" | "Exact")?,
	read Position: Codec<number>?,
	read Bits: number?,
}
--[=[
	@within Net
	@interface FloatOptions
	@tag Definitions
	.Clamp boolean? -- The sender saturates out-of-range values to [min, max] instead of raising.

	Options of [t.Float].
]=]
export type FloatOptions = {
	read Clamp: boolean?,
}
--[=[
	@within Net
	@interface StringOptions
	@tag Definitions
	.AllowControl boolean? -- Client-sent strings may hold the control and formatting characters [t.String] refuses.
	.NoRichText boolean? -- Client-sent strings may not contain `<`, so no rich-text markup.
	.Min number? -- The fewest bytes (default 0), checked on both sides: `{ Min = 1 }` refuses the empty string.
	.Compact boolean? -- For small messages: text of ASCII letters, digits, spaces and underscores takes a quarter fewer bytes (max at most 256).

	Options of [t.String].
]=]
export type StringOptions = {
	read AllowControl: boolean?,
	read NoRichText: boolean?,
	read Min: number?,
	read Compact: boolean?,
}
--[=[
	@within Net
	@interface LengthOptions
	@tag Definitions
	.Min number? -- The fewest bytes, items, entries or keys (default 0), checked on both sides.

	Options of [t.Buffer], [t.Array], [t.Map] and [t.Set].
]=]
export type LengthOptions = {
	read Min: number?,
}
--[=[
	@within Net
	@interface RefPolicy
	@tag Security
	.Within Instance? -- The instance must be a descendant of this one.
	.Owner "Self"? -- "Self": the instance must be in the sending player's Character or Backpack.
	.Bind boolean? -- Bind the instance to the signed payload with a 2-byte tag (default true).

	The policy of a [t.Ref] field, checked on the server.
]=]
export type RefPolicy = {
	read Within: Instance?,
	read Owner: "Self"?,
	read Bind: boolean?,
}

return nil
