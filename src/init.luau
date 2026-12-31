--!nocheck
-- Signet provides typed networking for Roblox. Requiring the module does not start
-- networking.

local Types = require(script.Types)
local Version = require(script.Version)
local T = require(script.Schema.T)
local Define = require(script.Schema.Define)
local Options = require(script.Schema.Options)
local Raise = require(script.Core.Raise)
local Api = require(script.Api)

export type Codec<T> = Types.Codec<T>
export type Codec2<O, I> = Types.Codec2<O, I>
export type Infer<S> = Types.Infer<S>
export type Input<S> = Types.Input<S>
export type Realm = Types.Realm
export type Connection = Types.Connection
export type Group = Types.Group
export type CancelToken = Types.CancelToken
export type Handle<T> = Types.Handle<T>
export type Ticket<D = any> = Types.Ticket<D>
export type TicketOptions = Types.TicketOptions
export type GuardContext = Types.GuardContext
export type Guard<O> = Types.Guard<O>
export type InvokeOptions = Types.InvokeOptions
export type CallContext = Types.CallContext
export type CallError = Types.CallError
export type CallResult<R> = Types.CallResult<R>
export type CallFailure = Types.CallFailure
export type DecodeResult<T> = Types.DecodeResult<T>
export type Definition<S, C> = Types.Definition<S, C>
export type Bundle<D> = Types.Bundle<D>
export type RateLimit = Types.RateLimit
export type CpuBudget = Types.CpuBudget
export type RatePreset = Types.RatePreset
export type Delivery = Types.Delivery
export type Priority = Types.Priority
export type BroadcastPolicy = Types.BroadcastPolicy
export type InvalidPolicy = Types.InvalidPolicy
export type EventOptions = Types.EventOptions
export type CallOptions = Types.CallOptions
export type ValueOptions = Types.ValueOptions
export type Audience = Types.Audience
export type DefineOptions = Types.DefineOptions
export type IterOptions = Types.IterOptions
export type OnLogOptions = Types.OnLogOptions
export type Severity = Types.Severity
export type ViolationKind = Types.ViolationKind
export type Violation = Types.Violation
export type ReadyInfo = Types.ReadyInfo
export type ClientReadyInfo = Types.ClientReadyInfo
export type HandshakeFailure = Types.HandshakeFailure
export type RejectReason = Types.RejectReason
export type WaitReadyFailure = Types.WaitReadyFailure
export type PlayerQueues = Types.PlayerQueues
export type PlayerStats = Types.PlayerStats
export type DroppedStats = Types.DroppedStats
export type RpcStats = Types.RpcStats
export type DefinitionStats = Types.DefinitionStats
export type FrameStats = Types.FrameStats
export type LaneStats = Types.LaneStats
export type LaneCounts = Types.LaneCounts
export type DecodeFailureCounts = Types.DecodeFailureCounts
export type TicketCounts = Types.TicketCounts
export type SignalCounts = Types.SignalCounts
export type ShieldCounts = Types.ShieldCounts
export type ResyncCounts = Types.ResyncCounts
export type SecurityStats = Types.SecurityStats
export type PhaseStats = Types.PhaseStats
export type NetStats = Types.NetStats
export type AuditFinding = Types.AuditFinding
export type AuditKind = Types.AuditKind
export type UseContext = Types.UseContext
export type Middleware = Types.Middleware
export type LogCode = Types.LogCode
export type LogLevel = Types.LogLevel
export type LogRecord = Types.LogRecord
export type SecurityMode = Types.SecurityMode
export type Limits = Types.Limits
export type Config = Types.Config
export type ServerApi = Types.ServerApi
export type ClientApi = Types.ClientApi
export type DebugApi = Types.DebugApi
export type RealmApi = Types.RealmApi
export type CustomCodec<T> = Types.CustomCodec<T>
export type CFrameOptions = Types.CFrameOptions
export type FloatOptions = Types.FloatOptions
export type StringOptions = Types.StringOptions
export type LengthOptions = Types.LengthOptions
export type RefPolicy = Types.RefPolicy
export type ServerListener<O> = Types.ServerListener<O>
export type ClientFirer<I> = Types.ClientFirer<I>
export type ServerFirer<I> = Types.ServerFirer<I>
export type ClientListener<O> = Types.ClientListener<O>
export type ServerDuplex<I, O> = Types.ServerDuplex<I, O>
export type ClientDuplex<I, O> = Types.ClientDuplex<I, O>
export type ServerResponder<QO, RI> = Types.ServerResponder<QO, RI>
export type ClientRequester<QI, RO> = Types.ClientRequester<QI, RO>
export type ServerRequester<QI, RO> = Types.ServerRequester<QI, RO>
export type ClientResponder<QO, RI> = Types.ClientResponder<QO, RI>
export type ServerValue<I, O> = Types.ServerValue<I, O>
export type ClientValue<O> = Types.ClientValue<O>

--[=[
	@class Net

	Require Signet from a shared ModuleScript and use [Net.Define] to declare the events, calls and values for
	both realms. Requiring the package alone does not start networking.
]=]
local Net = {}

--[=[
	@within Net
	@prop T t
	@tag Setup

	The codecs. A codec is at once the Luau type, the wire layout and the receiver's validation of one value.
	Use `local t = Net.T` to access them.
]=]
Net.T = T
--[=[
	@within Net
	@prop Version string
	@tag Setup

	The package version string.
]=]
Net.Version = Version.Package

--[=[
	@within Net
	@function Define
	@tag Definitions
	@param name string
	@param defs D
	@param options DefineOptions?
	@return Bundle<D>

	Declares events, calls and values in a named ModuleScript that both realms require. Each side accesses its
	own faces through the returned bundle's `.Server` or `.Client` table. Invalid schemas and options raise
	here. The handshake checks that both realms agree on the definition.

	```lua
	local t = Net.T
	local Combat = Net.Define("Combat", { Hit = Net.ToServer(t.U8) })
	```
]=]
-- Registers a shared schema by name and returns its server and client faces.
function Net.Define<D>(name: string, defs: D, options: Types.DefineOptions?): Types.Bundle<D>
	return Define.Define(name, defs, options, debug.info(2, "s")) :: any
end

--[=[
	@within Net
	@function ToServer
	@tag Definitions
	@param schema S
	@param options EventOptions?
	@return ToServerDefinition<S>

	Declares an event that clients send with [ClientFirer.Fire]. Use [ServerListener.On] to receive validated
	records and [ServerListener.Guard] to check them against game state.
]=]
-- Defines an event that clients send to the server.
function Net.ToServer<S>(schema: S, options: Types.EventOptions?): Types.ToServerDefinition<S>
	return Define.Spec("ToServer", schema, nil, options) :: any
end

--[=[
	@within Net
	@function ToClient
	@tag Definitions
	@param schema S
	@param options EventOptions?
	@return ToClientDefinition<S>

	Declares an event the server sends to one player with [ServerFirer.Fire] or broadcasts with
	[ServerFirer.FireAll]. Clients receive it through [ClientListener.On]. See [Delivery](../delivery.md) for
	ordering and broadcast options.
]=]
-- Defines an event that the server sends to clients.
function Net.ToClient<S>(schema: S, options: Types.EventOptions?): Types.ToClientDefinition<S>
	return Define.Spec("ToClient", schema, nil, options) :: any
end

--[=[
	@within Net
	@function Duplex
	@tag Definitions
	@param schema S
	@param options EventOptions?
	@return DuplexDefinition<S>

	Declares a two-way event with the same payload schema in both directions.
]=]
-- Defines a two-way event with one shared schema.
function Net.Duplex<S>(schema: S, options: Types.EventOptions?): Types.DuplexDefinition<S>
	return Define.Spec("Duplex", schema, nil, options) :: any
end

--[=[
	@within Net
	@function Call
	@tag Definitions
	@param request Q
	@param response R
	@param options CallOptions?
	@return CallDefinition<Q, R>

	Declares a request that a client sends to a server handler. [ClientRequester.Invoke] yields for the
	response and raises on transport failure. [ClientRequester.Try] returns the failure as data. Use [t.None]
	for an empty request. The default timeout is 10 seconds.
]=]
-- Defines a client request that a server handler answers.
function Net.Call<Q, R>(request: Q, response: R, options: Types.CallOptions?): Types.CallDefinition<Q, R>
	return Define.Spec("Call", request, response, options) :: any
end

--[=[
	@within Net
	@function CallClient
	@tag Definitions
	@param request Q
	@param response R
	@param options CallOptions?
	@return CallClientDefinition<Q, R>

	Declares a request that the server sends to one client's handler. The server validates the response
	against its schema. Client responses that use [t.Unknown] or [t.Custom] require an explicit opt-in.
]=]
-- Defines a server request that a client handler answers.
function Net.CallClient<Q, R>(request: Q, response: R, options: Types.CallOptions?): Types.CallClientDefinition<Q, R>
	return Define.Spec("CallClient", request, response, options) :: any
end

--[=[
	@within Net
	@function Value
	@tag Definitions
	@param schema S
	@param options ValueOptions?
	@return ValueDefinition<S>

	Declares a replicated value with optional player and group overrides. The default is checked at definition
	time. Delta replication sends changes after an initial keyframe. Clients read and observe the resulting
	value.
]=]
-- Defines a value that the server writes and clients observe.
function Net.Value<S>(schema: S, options: Types.ValueOptions?): Types.ValueDefinition<S>
	return Define.Spec("Value", schema, nil, options) :: any
end

--[=[
	@within Net
	@function ToServerArgs
	@tag Definitions
	@param signature F
	@param options EventOptions?
	@return ToServerArgsCodecs<F>

	A client-to-server event with positional arguments: `Net.ToServerArgs(function(position: Vector3, speed:
	number) end)(t.Vector3(), t.F32)`. The signature names the arguments on every face; its body never runs.
	See [Migrating from Zap](../migration/zap.md).
]=]
-- Defines a client-to-server event with named positional arguments.
function Net.ToServerArgs<F>(signature: F, options: Types.EventOptions?): Types.ToServerArgsCodecs<F>
	return Define.Curried("ToServer", signature, options) :: any
end

--[=[
	@within Net
	@function ToClientArgs
	@tag Definitions
	@param signature F
	@param options EventOptions?
	@return ToClientArgsCodecs<F>

	A server-to-client event with positional arguments; see [Net.ToServerArgs].
]=]
-- Defines a server-to-client event with named positional arguments.
function Net.ToClientArgs<F>(signature: F, options: Types.EventOptions?): Types.ToClientArgsCodecs<F>
	return Define.Curried("ToClient", signature, options) :: any
end

--[=[
	@within Net
	@function CallArgs
	@tag Definitions
	@param signature F
	@param options CallOptions?
	@return CallArgsCodecs<F>

	A client-to-server call with positional arguments. The response codec comes first:
	`Net.CallArgs(function(item: string, qty: number) end)(t.Bool, t.String(32), t.U8)`.
]=]
-- Defines a client-to-server call with named positional arguments.
function Net.CallArgs<F>(signature: F, options: Types.CallOptions?): Types.CallArgsCodecs<F>
	return Define.Curried("Call", signature, options) :: any
end

--[=[
	@within Net
	@function Iter
	@tag Delivery
	@param event { read On: (callback: (A...) -> ()) -> Connection }
	@param options IterOptions?
	@return () -> (number?, A...)

	Subscribes a bounded queue on first use. Iterate the face to drain the records received since the last
	loop.

	```lua
	for _, player, hit in Net.Iter(Combat.Server.Hit) do
	    print(player, hit)
	end
	```
]=]
-- Drains queued event records for a polling loop.
function Net.Iter<A...>(
	event: { read On: (callback: (A...) -> ()) -> Types.Connection },
	options: Types.IterOptions?
): () -> (number?, A...)
	return Api.Iter(event, options)
end

--[=[
	@within Net
	@function Use
	@tag Setup
	@param middleware Middleware
	@return Connection

	Installs a named hook for incoming events and call requests, or for outgoing events. Returning false drops
	the record. Installing a hook with the same name replaces it. Disconnect the returned connection to remove it.
]=]
-- Installs a named middleware hook and returns its connection.
function Net.Use(middleware: Types.Middleware): Types.Connection
	return Api.Realm.Use(Api.Default(), middleware)
end

--[=[
	@within Net
	@function Configure
	@tag Setup
	@param config Config

	Changes live configuration settings. Put settings that must apply before the first handshake in
	`ServerScriptService.SignetConfig`. See [Limits and defaults](../reference/limits-and-defaults.md).
]=]
-- Applies runtime configuration settings.
function Net.Configure(config: Types.Config): ()
	Api.Realm.Configure(Api.Default(), config)
end

--[=[
	@within Net
	@function Stats
	@tag Diagnostics
	@return NetStats

	A snapshot of this runtime's counters: per definition, frames, security, lanes.
]=]
-- Returns a snapshot of traffic, timing and security counters.
function Net.Stats(): Types.NetStats
	return Api.Realm.Stats(Api.Default())
end

--[=[
	@within Net
	@function OnLog
	@tag Diagnostics
	@param sink (record: LogRecord) -> ()
	@param options OnLogOptions?
	@return Connection

	Subscribes to log records. A yielding sink resumes independently of the operation being logged. Set
	`Replace = true` to suppress Signet's own output while the sink is connected.
]=]
-- Connects a sink to the runtime log.
function Net.OnLog(sink: (record: Types.LogRecord) -> (), options: Types.OnLogOptions?): Types.Connection
	return Api.OnLog(sink, options)
end

--[=[
	@within Net
	@function Flush
	@tag Delivery

	Sends what is queued now instead of at the next Heartbeat flush.
]=]
-- Sends queued records before the next Heartbeat.
function Net.Flush(): ()
	Api.Realm.Flush(Api.Default())
end

--[=[
	@within Net
	@function Stop
	@tag Lifecycle

	Stops this runtime; the next access creates a fresh one.
]=]
-- Stops the default runtime. The next access creates a fresh one.
function Net.Stop(): ()
	Api.Stop()
end

--[=[
	@within Net
	@function Now
	@tag Lifecycle
	@return number

	The server time in seconds, the same on every client (what [t.Timestamp] and `CallContext.Deadline` use).
]=]
-- Returns server time in seconds.
function Net.Now(): number
	return Api.Realm.Now(Api.Default())
end

--[=[
	@within Net
	@function Ping
	@tag Diagnostics
	@param player Player?
	@return number

	The measured round trip in seconds: to `player` on the server (0 without one), to the server on a client.
]=]
-- Returns the measured round-trip time in seconds.
function Net.Ping(player: Player?): number
	return Api.Realm.Ping(Api.Default(), player)
end

--[=[
	@within Net
	@function Near
	@tag Delivery
	@server
	@param origin Vector3
	@param radius number
	@param exclude Player?
	@return (player: Player) -> boolean

	Returns a predicate for [ServerFirer.FireFilter]. It selects players within the radius in studs using the
	configured player position and skips the excluded player.
]=]
-- Selects players within a radius in studs for filtered sends.
function Net.Near(origin: Vector3, radius: number, exclude: Player?): (player: Player) -> boolean
	return Api.Realm.Near(Api.Default(), origin, radius, exclude)
end

--[=[
	@within Net
	@function Group
	@tag Delivery
	@server
	@param name string
	@return Group

	Returns the named player group, creating it on first access. Use it with [ServerFirer.FireGroup] or
	[ServerValue.SetForGroup].
]=]
-- Returns the server's group for this name.
function Net.Group(name: string): Types.Group
	return Api.Realm.Group(Api.Default(), name)
end

--[=[
	@within Net
	@function Ok
	@tag Codecs
	@param value V
	@return { Ok: true, Value: V }

	`{ Ok = true, Value = value }`, the success case of a [t.Result] response.
]=]
-- Constructs a successful result carrying the value.
function Net.Ok<V>(value: V): { Ok: true, Value: V }
	return { Ok = true, Value = value }
end

--[=[
	@within Net
	@function Err
	@tag Codecs
	@param error E
	@return { Ok: false, Error: E }

	`{ Ok = false, Error = error }`, the failure case of a [t.Result] response.
]=]
-- Constructs a failed result carrying the error.
function Net.Err<E>(error: E): { Ok: false, Error: E }
	return { Ok = false, Error = error }
end

local Bytes: any = nil -- loaded on the first Encode or Decode

--[=[
	@within Net
	@function Encode
	@tag Codecs
	@param schema S
	@param value Input<S>
	@return buffer

	Writes a five-byte format and schema header followed by the encoded value. Use the buffer outside remotes,
	such as in a DataStore or Actor message. Invalid values raise. Instances, tickets and timestamps require a
	remote context.
]=]
-- Encodes a value into a buffer and raises if the schema refuses it.
function Net.Encode<S>(schema: S, value: Types.Input<S>): buffer
	Bytes = Bytes or require(script.Schema.Bytes)
	return Bytes.Encode(schema, value)
end

--[=[
	@within Net
	@function Decode
	@tag Codecs
	@param schema S
	@param bytes buffer
	@return DecodeResult<Infer<S>>

	Reads a buffer written by [Net.Encode] with the same schema, or one that differs only in its limits (a longer
	`t.String`, a larger `t.Map`). Malformed bytes and bytes of another schema return an error in the result.
]=]
-- Reads an encoded buffer and returns the value or a decoding error.
function Net.Decode<S>(schema: S, bytes: buffer): Types.DecodeResult<Types.Infer<S>>
	Bytes = Bytes or require(script.Schema.Bytes)
	return Bytes.Decode(schema, bytes)
end

--[=[
	@within Net
	@function CancelToken
	@tag Calls
	@return CancelToken

	A token that cancels the calls it is passed to (`InvokeOptions.Cancel`): `token:Cancel()`.
]=]
-- Creates a token for cancelling pending calls.
function Net.CancelToken(): Types.CancelToken
	return Api.CancelToken()
end

--[=[
	@within Net
	@function IsCallFailure
	@tag Calls
	@param value unknown
	@return boolean

	True when `value` is a `CallFailure` that `Invoke` raised (use it in `pcall` handlers).
]=]
-- Identifies a transport failure raised by Invoke.
function Net.IsCallFailure(value: unknown): boolean
	return Api.IsCallFailure(value)
end

--[=[
	@within Net
	@prop Debug DebugApi
	@tag Setup

	Diagnostics: [Debug.Why] explains dropped events, on live servers too; [Debug.Trace] prints decoded records and
	[Debug.Audit] lists what clients can reach unchecked, both in Studio.
]=]
Net.Debug = Api.Debug :: Types.DebugApi
--[=[
	@class Server

	The server lifecycle and security API on [Net.Server]. Calling a member from the other realm raises.
]=]
local Server = {}

--[=[
	@within Server
	@function OnReady
	@tag Lifecycle
	@server
	@param callback (player: Player, info: ReadyInfo) -> ()
	@return Connection

	Calls `callback` when a player's handshake completes (again after each re-handshake).
]=]
-- Connects a callback for each completed player handshake.
function Server.OnReady(callback: (player: Player, info: Types.ReadyInfo) -> ()): Types.Connection
	return Api.Server.OnReady(Api.Default(), callback)
end

--[=[
	@within Server
	@function IsReady
	@tag Lifecycle
	@server
	@param player Player
	@return boolean

	Returns whether this player's handshake is complete.
]=]
-- Returns whether this player's handshake is complete.
function Server.IsReady(player: Player): boolean
	return Api.Server.IsReady(Api.Default(), player)
end

--[=[
	@within Server
	@function WaitReady
	@tag Lifecycle
	@server
	@yields
	@param player Player
	@param timeout number?
	@return boolean

	Yields until the player completes the handshake. Returns false if the timeout in seconds expires.
]=]
-- Yields until the player is ready or the timeout expires.
function Server.WaitReady(player: Player, timeout: number?): boolean
	return Api.Server.WaitReady(Api.Default(), player, timeout)
end

--[=[
	@within Server
	@function OnHandshakeFailed
	@tag Lifecycle
	@server
	@param callback (player: Player, reason: HandshakeFailure, detail: string?) -> ()
	@return Connection

	Connects a callback that receives the player and failure reason. For a schema mismatch, the detail names
	the define. For a crypto failure it identifies the failed check. For a Hello timeout it distinguishes a
	missing Hello from a refused one.
]=]
-- Connects a callback for failed player handshakes.
function Server.OnHandshakeFailed(
	callback: (player: Player, reason: Types.HandshakeFailure, detail: string?) -> ()
): Types.Connection
	return Api.Server.OnHandshakeFailed(Api.Default(), callback)
end

--[=[
	@within Server
	@function OnViolation
	@tag Security
	@server
	@param callback (player: Player, violation: Violation) -> ()
	@return Connection

	Receives throttled reports for a player. A yielding callback resumes independently while the runtime
	continues processing.
]=]
-- Connects a callback for throttled violation reports.
function Server.OnViolation(callback: (player: Player, violation: Types.Violation) -> ()): Types.Connection
	return Api.Server.OnViolation(Api.Default(), callback)
end

--[=[
	@within Server
	@function Flag
	@tag Security
	@server
	@param player Player
	@param reason string
	@param severity Severity

	Records a game-detected violation with the supplied reason and severity. Look for the Game kind in
	[Server.OnViolation].
]=]
-- Reports a game-detected violation for the player.
function Server.Flag(player: Player, reason: string, severity: Types.Severity): ()
	return Api.Server.Flag(Api.Default(), player, reason, severity)
end

--[=[
	@within Server
	@function Score
	@tag Security
	@server
	@param player Player
	@return number

	Returns the player's violation score.
]=]
-- Returns the player's violation score.
function Server.Score(player: Player): number
	return Api.Server.Score(Api.Default(), player)
end

--[=[
	@within Server
	@function IsQuarantined
	@tag Security
	@server
	@param player Player
	@return boolean

	Returns whether the player is quarantined.
]=]
-- Returns whether the player is quarantined.
function Server.IsQuarantined(player: Player): boolean
	return Api.Server.IsQuarantined(Api.Default(), player)
end

--[=[
	@within Server
	@function Unquarantine
	@tag Security
	@server
	@param player Player

	Clears the score and quarantine. A player released from quarantine negotiates a new session key.
]=]
-- Clears the player's quarantine and violation score.
function Server.Unquarantine(player: Player): ()
	return Api.Server.Unquarantine(Api.Default(), player)
end

--[=[
	@within Server
	@function Grant
	@tag Security
	@server
	@param player Player
	@param define string

	Grants access to the named define for one player. Use this for definitions with a Granted audience.
]=]
-- Grants a player access to a restricted define.
function Server.Grant(player: Player, define: string): ()
	return Api.Server.Grant(Api.Default(), player, define)
end

--[=[
	@within Server
	@function Revoke
	@tag Security
	@server
	@param player Player
	@param define string

	Revokes a player's grant for the named define. Subsequent sends through that player's faces are refused
	locally.
]=]
-- Revokes a player's access to a restricted define.
function Server.Revoke(player: Player, define: string): ()
	return Api.Server.Revoke(Api.Default(), player, define)
end

--[=[
	@within Server
	@function MarkDecoy
	@tag Security
	@server
	@param path string

	Marks a shared member that the game never fires. A client that fires it receives a critical decoy
	violation and is quarantined immediately.
]=]
-- Marks a shared member as a decoy that triggers quarantine when a client fires it.
function Server.MarkDecoy(path: string): ()
	return Api.Server.MarkDecoy(Api.Default(), path)
end

--[=[
	@within Server
	@function OnBacklog
	@tag Lifecycle
	@server
	@param callback (player: Player, bytes: number) -> ()
	@return Connection

	Connects a callback that receives the player and queued reliable bytes when the queue crosses the
	configured soft limit.
]=]
-- Connects a callback for players whose reliable queue crosses the soft limit.
function Server.OnBacklog(callback: (player: Player, bytes: number) -> ()): Types.Connection
	return Api.Server.OnBacklog(Api.Default(), callback)
end

--[=[
	@within Server
	@function OnResyncNeeded
	@tag Lifecycle
	@server
	@param callback (player: Player) -> ()
	@return Connection

	Connects a callback when a player's reliable queue exceeds the hard limit and is dropped. Use it to resend
	the player's full state.
]=]
-- Connects a callback for players whose reliable backlog was dropped.
function Server.OnResyncNeeded(callback: (player: Player) -> ()): Types.Connection
	return Api.Server.OnResyncNeeded(Api.Default(), callback)
end

--[=[
	@within Server
	@function SetBudget
	@tag Delivery
	@server
	@param player Player
	@param bytesPerSecond number

	Sets that player's server-to-client budget (bytes per second).
]=]
-- Sets the player's outbound budget in bytes per second.
function Server.SetBudget(player: Player, bytesPerSecond: number): ()
	return Api.Server.SetBudget(Api.Default(), player, bytesPerSecond)
end

--[=[
	@within Server
	@function StatsFor
	@tag Diagnostics
	@server
	@param player Player
	@return PlayerStats

	Returns this player's queue, traffic and security counters.
]=]
-- Returns this player's queue, traffic and security counters.
function Server.StatsFor(player: Player): Types.PlayerStats
	return Api.Server.StatsFor(Api.Default(), player)
end

--[=[
	@within Server
	@function RotateGroupKey
	@tag Security
	@server

	Rotates the broadcast group key at most once every five seconds.
]=]
-- Requests a rotation of the broadcast group key.
function Server.RotateGroupKey(): ()
	return Api.Server.RotateGroupKey(Api.Default())
end

--[=[
	@within Server
	@function Issue
	@tag Security
	@server
	@param player Player
	@param scope string
	@param data D?
	@param options TicketOptions?
	@return Ticket<D>

	Issues a ticket for one player and a scope of 1 to 64 bytes. A matching [t.Ticket] field redeems it before
	middleware and handlers. Only the server can retrieve the bound data with [Server.TicketData].
]=]
-- Issues a scoped ticket for one player, optionally binding server-side data.
function Server.Issue<D>(player: Player, scope: string, data: D?, options: Types.TicketOptions?): Types.Ticket<D>
	return Api.Server.Issue(Api.Default(), player, scope, data, options)
end

--[=[
	@within Server
	@function Void
	@tag Security
	@server
	@param ticket Ticket<any>
	@return boolean

	Withdraws a ticket. Returns true if it could still be redeemed.
]=]
-- Withdraws a ticket and returns whether it was still redeemable.
function Server.Void(ticket: Types.Ticket<any>): boolean
	return Api.Server.Void(Api.Default(), ticket)
end

--[=[
	@within Server
	@function TicketData
	@tag Security
	@server
	@param ticket Ticket<D>
	@return D?

	Returns the data bound to a redeemed ticket. The result is nil before first redemption, 60 seconds after
	expiry, or after the player leaves.
]=]
-- Returns the data bound to a redeemed ticket while the server retains it.
function Server.TicketData<D>(ticket: Types.Ticket<D>): D?
	return Api.Server.TicketData(Api.Default(), ticket)
end

--[=[
	@within Net
	@prop Server Server
	@tag Setup
	@server

	Provides the server's handshake, security, budget and ticket operations. Use [Server.OnReady] to subscribe
	to player readiness.
]=]
Net.Server = table.freeze(Server)
--[=[
	@class Client

	The client lifecycle API on [Net.Client]. Calling a member from the other realm raises.
]=]
local Client = {}

--[=[
	@within Client
	@function OnReady
	@tag Lifecycle
	@client
	@param callback (info: ClientReadyInfo) -> ()
	@return Connection

	Calls `callback` when the handshake completes (again after each re-handshake).
]=]
-- Connects a callback for each completed handshake.
function Client.OnReady(callback: (info: Types.ClientReadyInfo) -> ()): Types.Connection
	return Api.Client.OnReady(Api.Default(), callback)
end

--[=[
	@within Client
	@function IsReady
	@tag Lifecycle
	@client
	@return boolean

	Returns whether this client's handshake is complete.
]=]
-- Returns whether this client's handshake is complete.
function Client.IsReady(): boolean
	return Api.Client.IsReady(Api.Default())
end

--[=[
	@within Client
	@function WaitReady
	@tag Lifecycle
	@client
	@yields
	@param timeout number?
	@return boolean
	@return WaitReadyFailure?

	Yields until the handshake completes, the server rejects it, or the timeout expires. Returns true on
	readiness or false and a failure reason. The timeout defaults to 30 seconds.
]=]
-- Yields until ready, rejected or timed out and returns the outcome.
function Client.WaitReady(timeout: number?): (boolean, Types.WaitReadyFailure?)
	return Api.Client.WaitReady(Api.Default(), timeout)
end

--[=[
	@within Client
	@function OnRejected
	@tag Lifecycle
	@client
	@param callback (reason: RejectReason) -> ()
	@return Connection

	Receives the reason the server rejected the handshake.
]=]
-- Connects a callback for a rejected handshake.
function Client.OnRejected(callback: (reason: Types.RejectReason) -> ()): Types.Connection
	return Api.Client.OnRejected(Api.Default(), callback)
end

--[=[
	@within Client
	@function OnQuarantined
	@tag Security
	@client
	@param callback () -> ()
	@return Connection

	Receives a notification when the server quarantines this client and drops its traffic.
]=]
-- Connects a callback for quarantine of this client.
function Client.OnQuarantined(callback: () -> ()): Types.Connection
	return Api.Client.OnQuarantined(Api.Default(), callback)
end

--[=[
	@within Net
	@prop Client Client
	@tag Setup
	@client

	Provides the client's handshake and quarantine notifications. Use [Client.WaitReady] to wait for the
	handshake outcome.
]=]
Net.Client = table.freeze(Client)

-- The cast keeps internal functions out of Net's public type.
local Seams = Net :: any
Seams._Start = Api.Start
Seams._Internal = Api.Internal -- unavailable on published clients

-- Names from other libraries help us suggest the matching Signet function.
local ELSEWHERE = table.freeze({
	[" event remoteevent bindableevent unreliableevent unreliableremoteevent remote signal message packet "] = "Make an event with Net.ToServer, Net.ToClient or Net.Duplex.",
	[" function remotefunction bindablefunction request invoke rpc query method "] = "Make a call with Net.Call, or with Net.CallClient when the server asks a client.",
	[" state store property remoteproperty atom replicated "] = "Make a value that clients follow with Net.Value.",
	[" namespace module service bridge schema new create "] = "Net.Define names a table of events, calls and values that both realms require.",
	[" start boot init initialize "] = "Signet starts on its own when the game runs; you do not call Net.Start.",
	[" fire fireserver fireclient fireall fireallclients send on once connect listen handle "] = "Send, listen and answer on the member itself, as in require(...).Server.Hit.On.",
})

local function hintFor(key: string): string
	local realms = {}
	for realm, api in { Server = Server, Client = Client, Debug = Net.Debug } :: { [string]: any } do
		for name in api do
			if string.lower(name) == string.lower(key) then
				table.insert(realms, `Net.{realm}.{name}`)
			end
		end
	end
	if #realms > 0 then
		table.sort(realms)
		return `Use {table.concat(realms, " or ")}.`
	end
	for words, hint in ELSEWHERE do
		if string.find(words, ` {string.lower(key)} `, 1, true) ~= nil then
			return hint
		end
	end
	local names = {}
	for name in Net do
		if string.sub(name, 1, 1) ~= "_" then
			table.insert(names, name)
		end
	end
	table.sort(names)
	local guess = Options.DidYouMean(key, names, true)
	return if guess ~= nil then `Did you mean Net.{guess}?` else `Net has {table.concat(names, ", ")}.`
end

-- Report an unknown name at the lookup so the caller sees which name is wrong.
-- Returning nil would only give "attempt to call a nil value" later.
setmetatable(
	Seams,
	table.freeze({
		__index = function(_, key: any)
			if type(key) ~= "string" or string.match(key, "^%a") == nil then
				return nil -- missing _Internal on a live client
			end
			Raise.User(`Signet: there is no Net.{key}. {hintFor(key)}`)
		end,
	})
)

return table.freeze(Net)
