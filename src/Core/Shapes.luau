--!strict
-- These types are shared within Signet. Public types live in Types.luau.

local Types = require(script.Parent.Parent.Types)

export type Realm = "Server" | "Client"
export type Direction = "C2S" | "S2C"
export type Lane = "H" | "R" | "B" | "U" | "V"
export type Disconnect = () -> ()
-- Player access goes through Host so real Players and simulated players share the same
-- engine.
export type PlayerRef = any
export type Connection = Types.Connection

export type NodeKind =
	"U8"
	| "U16"
	| "U24"
	| "U32"
	| "I8"
	| "I16"
	| "I24"
	| "I32"
	| "VarUInt"
	| "VarInt"
	| "F16"
	| "F24"
	| "F32"
	| "F64"
	| "RawF32"
	| "RawF64"
	| "Int"
	| "Float"
	| "Clamp"
	| "Angle"
	| "Timestamp"
	| "Bool"
	| "None"
	| "String"
	| "Buffer"
	| "Literal"
	| "Enum"
	| "EnumItem"
	| "Vector3"
	| "Vector2"
	| "CFrame"
	| "Color3"
	| "Color3Hdr"
	| "UDim"
	| "UDim2"
	| "BrickColor"
	| "NumberRange"
	| "NumberSequence"
	| "ColorSequence"
	| "DateTime"
	| "Instance"
	| "Player"
	| "AnyInstance"
	| "Ref"
	| "Handle"
	| "Optional"
	| "Array"
	| "Map"
	| "Set"
	| "Struct"
	| "Variant"
	| "Either"
	| "Result"
	| "Unknown"
	| "Custom"
	| "Wrap"
	| "Ticket"

export type CustomSpec = {
	Id: string,
	MinSize: number,
	MaxSize: number,
	Write: (b: buffer, offset: number, value: any) -> number,
	Read: (b: buffer, offset: number, available: number) -> (any, number),
	Validate: ((value: any) -> boolean)?,
}

export type RefPolicySpec = { Within: Instance?, Owner: "Self"?, Bind: boolean }

-- Ordinary structs can have a Kind field too. Use Node.IsNode to recognise a frozen
-- schema node.
export type SchemaNode = {
	Kind: NodeKind,
	Min: number?,
	Max: number?,
	Step: number?,
	Clamp: boolean?, -- sender clamps values for the Float option or Clamp node
	MaxLength: number?,
	-- Strings, buffers, arrays, maps and sets use Min. Store zero as nil so the schema
	-- digest stays the same when Min is omitted.
	MinLength: number?,
	LengthDefaulted: boolean?,
	AllowControl: boolean?,
	NoRichText: boolean?,
	-- Literal and Enum members keep declaration order. The wire index is the position
	-- minus one.
	Values: { any }?,
	EnumName: string?,
	ClassName: string?,
	Policy: RefPolicySpec?,
	Component: SchemaNode?, -- Vector3 or Vector2 component, defaulting to F32
	Rotation: ("Auto" | "Aligned" | "Quat" | "Exact")?,
	Bits: number?,
	Position: SchemaNode?,
	Inner: SchemaNode?,
	Item: SchemaNode?,
	Key: SchemaNode?,
	Value: SchemaNode?,
	Fields: { [string]: SchemaNode }?,
	FieldOrder: { string }?, -- sorted struct keys in wire order
	Cases: { [string]: SchemaNode }?,
	CaseOrder: { string }?, -- sorted variant names with tags starting at zero
	A: SchemaNode?,
	B: SchemaNode?,
	Ok: SchemaNode?,
	Err: SchemaNode?,
	Custom: CustomSpec?,
	ToWire: ((any) -> any)?,
	FromWire: ((any) -> any)?,
	-- A t.Refine wraps Inner and keeps its value type. This text describes accepted
	-- values in errors.
	Refine: string?,
	-- A Wrap of Signet's own has a name, such as Uuid. Class is the typeof of its values
	-- and Takes describes them in errors.
	Name: string?,
	Class: string?,
	Takes: string?,
}

-- Static sizes are in bytes unless the field names another unit.
export type SizeInfo = {
	MinSize: number, -- smallest legal encoding (header bits rounded per scope)
	MaxSize: number?,
	-- Block allocation and column layouts need equal minimum and maximum sizes with no
	-- references, varints or generic data.
	Fixed: number?,
	-- Bool and optional elements need one bit. Other elements use eight times MinSize
	-- with a minimum of eight bits before layout adjustments.
	MinElemBits: number,
	Refs: number,
	MaxRetained: number, -- estimated worst-case retained bytes
	Amp: number, -- worst-case retained bytes per wire byte
	-- When elements carry no bytes, RefAmp gives retained bytes per reference.
	-- Otherwise it is zero.
	RefAmp: number,
	Generic: boolean, -- t.Unknown or t.Custom subject to the generic ceiling
	VarInts: boolean,
}

export type CompileOptions = {
	Direction: Direction, -- client sends add binding tags and string and Instance checks
	Path: string,
	AllowUnknown: boolean?,
	AllowCustom: boolean?,
	Studio: boolean?,
	Warn: ((code: string, message: string) -> ())?,
	-- The signature's debug.info gives only the arity. Keep parameter names for errors
	-- such as argument 2 (speed).
	ArgNames: { string }?,
}

-- Encodes one body and returns the current buffer, cursor and optional failure status.
-- Growth and appended references remain uncommitted. The caller rolls back on a failure
-- status or error.
export type EncodeFn = (s: Stream, b: buffer, c: number, ...any) -> (buffer, number, number?)

-- Decodes Arity values into out starting at index `at` and returns the status and
-- cursor. Value errors and races consume the whole body. Structural errors invalidate
-- the cursor. Skip validates without allocating output or writing to it. Malformed
-- input must never raise an error.
export type DecodeFn = (r: Reader, c: number, out: { any }, at: number) -> (number, number)

export type CompiledCodec = {
	Path: string,
	Direction: Direction,
	Node: SchemaNode?,
	Args: { SchemaNode }?,
	Tuple: boolean,
	-- An event supplies zero values for t.None, one for a single value or struct and up
	-- to eight for a tuple. Call requests allow seven tuple arguments.
	Arity: number,
	Size: SizeInfo,
	Encode: EncodeFn,
	Decode: DecodeFn,
	-- A valid value returns nil. Otherwise Explain reports a field or argument
	-- error without raising.
	Explain: (...any) -> string?,
	ExplainNoValue: (...any) -> string?,
	-- In Studio, Encode refuses a likely misspelling of an optional field.
	Misnamed: ((...any) -> boolean)?,
	-- Admission budgets use the estimated heap bytes per value.
	HeapCharge: number,
	-- Numeric accepts one or two U8, U16 or F32 arguments.
	_EncodeMode: ("Plain" | "Numeric" | "Struct" | "Bools")?,
	-- Struct and Bools support direct encoding after Stream checks types and capacity.
	_Numbers: { string }?,
	_MaybeNumbers: ({ string } | false)?,
	_Vectors: ({ string } | false)?,
	_Texts: ({ string } | false)?,
	_Room: number?, -- maximum body bytes less string and buffer capacities, set with _Numbers
	-- Compile.Checked supplies an encoder that performs Stream's checks itself, or
	-- false if none qualifies.
	_Checked: (EncodeFn | false)?,
	Private: { [string]: any },
}

-- A stream commits each append only on success. A value stream holds one body
-- without a wire ID. Each record gets a fresh generic budget. Copies carry the
-- charge. For a fragmented record, only the last fragment carries it.
export type Stream = {
	Buf: buffer,
	Cap: number,
	N: number, -- committed bytes [0, N)
	-- References through RefCommitted belong to committed records. The current encode
	-- owns the rest through RefN.
	Refs: { any },
	RefN: number,
	RefCommitted: number,
	Count: number,
	Ends: { number }, -- byte offset after record k
	RefEnds: { number }, -- reference count after record k
	Prio: { number },
	-- Born records the send Heartbeat. Server Low records and held client records use a
	-- time instead.
	Born: { number },
	-- Statistics, hold queues and shedding use the member that produced each record.
	-- Control records have no member.
	Member: { any },
	Head: number, -- first pending record (records [Head, Count] are pending)
	HeadOff: number, -- byte offset of Head or its unsent remainder after fragmentation
	HeadRef: number, -- ref offset of record Head
	Gen: { number },
	GenericLeft: number, -- remaining budget for this encode or assembled frame

	Heap: number, -- retained bytes matching the decoder's charge

	Hwm: number, -- peak usage in the current ten-second shrink window
	HwmAt: number,
	-- Stream.AppendPacked stores Count bodies of one member in Buf[HeadOff, N) without
	-- IDs or individual record entries.
	_PackMs: any,
	_PackWire: number?,
	_PackBody: number?,
	_PackPrio: number?,
	_PackBorn: number?,
	_PoolSlot: number?,
	_PoolOwner: thread?,
}

export type Reader = {
	Buf: buffer,
	Limit: number, -- end of the readable region (exclusive)
	Refs: { any }, -- frame references starting at the remote's second argument
	RefCount: number,
	RefCursor: number,
	Direction: Direction,
	Skip: boolean, -- validate without output when the rate bucket refuses a token
	HeapUsed: number, -- actual container charges debited by this decode
	GenericLeft: number, -- remaining frame budget for t.Unknown and t.Custom
	ServerTime: number, -- server time at arrival for t.Timestamp
	MaxRewind: number, -- inbound timestamp clamp in seconds
	Sender: PlayerRef?,
	Host: Host?,
	FailStatus: number, -- first event failure in Const.Status or zero
	ReadFailure: string?, -- custom Read failure for this frame
	-- WrapRaised keeps the reason and the first 200 bytes of the callback error.
	WrapError: string?,
	FailPath: string?, -- description of the first failure, including Net.Decode errors
	DeferPath: boolean?, -- locate the first bad element before describing its field
	Interpreted: boolean,
	-- Security/Tickets redeems the client tickets read since Reset once per record.
	TicketN: number,
	Tickets: { string },
	TicketScopes: { string },
}

-- Definitions and members -----------------------------------------------------
export type MemberKind = "ToServer" | "ToClient" | "Duplex" | "Call" | "CallClient" | "Value"

export type DefinitionSpec = {
	Kind: MemberKind,
	-- Define normalises event and value schemas from nodes, struct tables or array
	-- shorthand.
	Payload: any?,
	Request: any?,
	Response: any?,
	Args: { any }?, -- one codec per tuple parameter, requests only for calls
	Tuple: boolean,
	Options: { [string]: any }?,
}

export type NormalizedOptions = {
	Delivery: "Reliable" | "Unreliable" | "Latest" | "Unordered",
	LatestKey: string?,
	Refresh: number?, -- seconds before resending an unchanged server Latest key
	Priority: "High" | "Normal" | "Low" | "Bulk",
	RateLimit: { PerSecond: number, Burst: number }?, -- nil for server-sent-only members
	RatePreset: string?,
	Cost: number,
	QueueBeforeReady: boolean,
	Hot: boolean, -- Hot rank from Hot, Unreliable or Latest
	Broadcast: "Auto" | "Always" | "Never",
	Chunk: boolean,
	-- Each runtime resolves nil to Error in Studio or Drop in live games.
	OnInvalid: ("Error" | "Drop")?,
	AllowUnknown: boolean,
	AllowCustom: boolean,
	HandlerCpu: { PerSecond: number, Burst: number }?,
	-- The Studio audit reads this validation declaration. The define hash excludes it.
	Validated: ("Handler" | "Middleware")?,

	Timeout: number,
	InFlight: number,
	Idempotent: boolean,
	CancelOnTimeout: boolean,
	Delta: boolean?, -- Net.Value field changes relative to the client's version
}

export type MemberRecord = {
	Define: any, -- DefineRecord typed as any to avoid a type cycle
	Name: string,
	Path: string,
	FullName: string,
	Kind: MemberKind,
	Tuple: boolean,
	Arity: number,
	C2S: boolean,
	S2C: boolean,
	C2SIndex: number?, -- one-based index in Define.C2S
	S2CIndex: number?,
	Options: NormalizedOptions,

	Schema: SchemaNode?,
	Args: { SchemaNode }?,
	RequestSchema: SchemaNode?,
	ResponseSchema: SchemaNode?,
	Payload: { C2S: CompiledCodec?, S2C: CompiledCodec? },
	Request: { C2S: CompiledCodec?, S2C: CompiledCodec? },
	Response: { C2S: CompiledCodec?, S2C: CompiledCodec? },
	Default: any, -- validated default or schema zero with plain tables frozen
	Delta: any?, -- Codec/Delta plan for values with Delta enabled
	Hash0: number, -- first of two 32-bit member hash lanes from Schema/Canon
	Hash1: number,
	Label: string,
}

export type DefineRecord = {
	Name: string,
	Serial: number, -- increasing VM identifier for hot reload order
	Members: { MemberRecord }, -- sorted by Path
	ByPath: { [string]: MemberRecord },
	-- Each direction orders members by Hot rank and then Path. The position gives the
	-- canonical index.
	C2S: { MemberRecord },
	S2C: { MemberRecord },
	HotC2S: number,
	HotS2C: number,
	Tree: { [string]: any }, -- namespace of member records and subtrees mirrored by faces
	Hash0: number,
	Hash1: number,
	HashHex: string, -- sixteen lowercase hex digits
	NameHash0: number,
	NameHash1: number,
	Audience: "Everyone" | "Granted",
	Lazy: boolean,
	ModuleName: string?, -- chunk captured by Net.Define with debug.info
	Units: number, -- solver cost of one unit per struct and four per tuple
}

-- Runtime dependencies --------------------------------------------------------
-- Synchronous callbacks would reenter shared sealing buffers. The transport copies
-- outgoing buffers and delivers asynchronously.
export type Transport = {
	Realm: Realm,
	-- The last frame on a lane can be sealed again only if the transport copies the
	-- frame before returning and never calls back synchronously.
	Spares: { [Lane]: buffer? }?,

	FireClient: (lane: Lane, player: PlayerRef, frame: buffer, ...any) -> (),
	FireAllClients: (lane: Lane, frame: buffer, ...any) -> (),

	FireServer: (lane: Lane, frame: buffer, ...any) -> (),
	-- Connect every lane before HELLO. Server handlers receive the player before the
	-- arguments. Client handlers receive only the arguments.
	Connect: (lane: Lane, handler: (...any) -> ()) -> Disconnect,
	-- The startup check returns nil if firing works or the reason for SANDBOXED_REMOTE.
	SelfCheck: () -> string?,
	Release: () -> (),
}

export type Clock = {
	Now: () -> number, -- monotonic seconds for timers and deadlines
	ServerTime: () -> number, -- synchronised server time in seconds
	Cpu: () -> number, -- real seconds for CPU budgets even in simulations
	-- Count steps in place of CPU time for simulated server key work so a join takes
	-- the same number of frames on any machine.
	Steps: (() -> number)?,
}

export type Scheduler = {
	-- Heartbeat dt is in seconds.
	OnHeartbeat: (callback: (dt: number) -> ()) -> Disconnect,
	Spawn: (fnOrThread: any, ...any) -> thread, -- immediate start as in task.spawn
	Defer: (fnOrThread: any, ...any) -> thread, -- end of the current cycle as in task.defer
	Delay: (seconds: number, fn: (...any) -> (), ...any) -> any,
	Cancel: (handle: any) -> (),
	-- Studio and live games use task.wait. Simulations yield the simulation coroutine.
	Wait: (seconds: number?) -> number,
}

export type Entropy = {
	-- Supply at least 64 bytes of best-effort entropy. Simulations use deterministic
	-- seeds.
	Seed: () -> buffer,
	-- Each handshake reseed mixes in os.clock jitter. Simulations supply deterministic
	-- bytes.
	Jitter: () -> buffer,
}

-- The engine uses Host for player access and Studio flags so it need not read game
-- directly.
export type Host = {
	IsStudio: boolean,
	IsRunning: boolean,
	IsLive: boolean, -- a published server (OFF_MODE_PUBLISHED)
	GetPlayers: () -> { PlayerRef },
	OnPlayerAdded: (callback: (player: PlayerRef) -> ()) -> Disconnect,
	OnPlayerRemoving: (callback: (player: PlayerRef) -> ()) -> Disconnect,
	IsPlayer: (value: any) -> boolean,
	InPlayers: (player: PlayerRef) -> boolean,
	UserId: (player: PlayerRef) -> number,
	Name: (player: PlayerRef) -> string,
	-- Use the round trip in seconds from GetNetworkPing. A client cannot supply its own
	-- measurement.
	Ping: (player: PlayerRef?) -> number,
	RootPosition: (player: PlayerRef) -> Vector3?, -- cached HumanoidRootPart position for Net.Near
	OwnsInstance: (player: PlayerRef, instance: Instance) -> boolean, -- t.Ref Owner = "Self"
	Kick: (player: PlayerRef, message: string) -> (),
	LocalPlayer: PlayerRef?,
	IsLoaded: (() -> boolean)?,
	IsResimulating: () -> boolean,
	NeverResimulates: boolean?, -- no server authority, so sends can skip resimulation checks
	BindToClose: (callback: () -> ()) -> (),
	-- The attribute guards against a second copy. Set it when a value is supplied and
	-- return the current stamp.
	OwnerStamp: (realm: Realm, value: string?) -> string?,
	-- The server publishes a 32-byte static key. Clients read nil until the key is
	-- known.
	ServerKey: ((value: buffer?) -> buffer?)?,
	-- The server publishes Off or Integrity. Clients read nil until the mode is known.
	ServerMode: ((value: string?) -> string?)?,
	-- Use the optional 32-byte Blake3 digest only after its known-answer test passes.
	Blake3: ((buffer) -> buffer)?,
	-- An owner names its same-realm BindableEvent bridge by token. Disconnecting the
	-- listener removes it.
	ActorBridgeListen: ((callback: (...any) -> (), owner: string) -> Disconnect)?,
	ActorBridgeSend: ((owner: string, ...any) -> boolean)?,
	-- Net.Debug queries another copy through a BindableFunction named by owner token.
	-- DebugAsk returns false if nobody answers.
	DebugListen: ((answer: (...any) -> ...any, owner: string) -> Disconnect)?,
	DebugAsk: ((owner: string, ...any) -> (boolean, ...any))?,
	-- The old callback's script has left the game and the new callback belongs to
	-- another script.
	Replaced: ((old: (...any) -> ...any, new: (...any) -> ...any) -> boolean)?,
}

export type Seams = {
	Transport: Transport,
	Clock: Clock,
	Scheduler: Scheduler,
	Entropy: Entropy,
	Host: Host,
}

export type RuntimeOptions = {
	Realm: Realm,
	Name: string?,
	Transport: Transport,
	Clock: Clock,
	Scheduler: Scheduler,
	Entropy: Entropy,
	Host: Host,
	Config: Types.Config?,
	Kernel: ("Lazy" | "Bor")?, -- test override for the kernel chosen by Security/Select
	Default: boolean?, -- default VM runtime from Boot or Net._Start, false in simulations
}

export type ResolvedConfig = {
	Profile: {
		Mode: "Off" | "Integrity",
		TagBytes: number,
		SaltIds: boolean,
		Mac: "Hybrid" | "Poly1305" | "Blake3",
		AllowOffLive: boolean,
		ServerToClient: "Signed" | "Unsigned",
	},
	Server: {
		Policy: "Report" | "Quarantine" | "Kick",
		KickMessage: string,
		GuardStrike: "None" | "Low",
		Limits: ResolvedLimits,
		OutboundBytesPerSecond: number,
		OutboundBurst: number,
		BacklogSoft: number,
		BacklogHard: number,
		MemoryCeiling: number,
		LowMaxAge: number,
		HelloTimeout: number,
		ConfirmTimeout: number,
		KickOnTimeout: boolean,
		RotateEvery: number,
		PlayerPosition: ((player: PlayerRef) -> Vector3?)?,
		MaxRewind: number,
		HandlerCpu: { PerSecond: number, Burst: number },
		ShieldCpu: number,
		ClientFlush: "Timer" | "Phase",
	},
	Client: { KeyExchange: "X25519" | "ServerRandom" | "Auto" },
	Debug: { ProfileDetail: boolean, SizeTable: boolean },
}

-- WELCOME carries this 46-byte limits block in field order.
export type ResolvedLimits = {
	RelFps: number,
	RelFpsBurst: number,
	RelBps: number,
	RelBpsBurst: number,
	UnrelFps: number,
	UnrelFpsBurst: number,
	UnrelBps: number,
	UnrelBpsBurst: number,
	MaxRelFrame: number,
	MaxUnrel: number,
	EventsPerFrame: number,
	EventsPerSecond: number,
	EventsBurst: number,
	HeapPerSecond: number,
	HeapBurst: number,
	RpcInFlightTotal: number,
	FlushHz: number,
}

export type Profile = {
	Byte: number,
	Mode: number,
	TagBytes: number,
	SaltIds: boolean,
	-- Integrity bit 5 selects the server-wide hybrid MAC. Adding bit 7 selects Blake3
	-- for every signed frame.
	Blake3: boolean | "All",
	-- Integrity bit 6 omits server-to-client tags and reliable sequence numbers. B and
	-- V retain the epoch. WELCOME and client sends stay signed.
	PlainS2C: boolean,
}

export type RuntimeSignals = {
	Ready: Signal,
	HandshakeFailed: Signal,
	Violation: Signal,
	Backlog: Signal,
	ResyncNeeded: Signal,
	Rejected: Signal,
	Quarantined: Signal,
	Stopped: Signal, -- fired by Runtime.Stop on either side
}

export type Signal = {
	Connect: (self: Signal, callback: (...any) -> ()) -> Connection,
	Fire: (self: Signal, ...any) -> (),
	DisconnectAll: (self: Signal) -> (),
	Count: (self: Signal) -> number,
}

-- Runtime and member state ----------------------------------------------------
export type Runtime = {
	Id: number, -- VM-unique
	Name: string,
	Realm: Realm,
	Default: boolean,
	Transport: Transport,
	Clock: Clock,
	Scheduler: Scheduler,
	Entropy: Entropy,
	Host: Host,
	Config: ResolvedConfig,
	Profile: Profile,
	Studio: boolean,
	EditMode: boolean,
	State: "Created" | "Started" | "Stopped",
	Frame: number, -- Heartbeat counter (Stream.Born)
	-- The server counts every Heartbeat even if no flush runs. Each new flush owner
	-- also advances the count used for Gate's PHASE timestamp.
	Heartbeats: number,
	FrameNow: number, -- Clock.Now() at the start of this Heartbeat
	ServerTimeNow: number, -- Clock.ServerTime() for this Heartbeat's GuardContext.Now
	Defines: { [DefineRecord]: DefineState },
	DefineList: { DefineState },
	DefinesByName: { [string]: DefineState },
	Members: { [MemberRecord]: MemberState },
	Signals: RuntimeSignals,
	Stats: StatsStore,
	Faces: { [DefineRecord]: { Server: any?, Client: any? } },
	Api: any?,
	-- The first use of crypto fills in the selected kernels and successful self-test
	-- results.
	Crypto: any,
	Registry: any, -- ID pools, dense lookups and per-player grants by define name
	PlayerStates: { [PlayerRef]: PlayerState },
	Sessions: { [PlayerRef]: ServerSession },
	ReasmOpen: { [ServerSession]: true }?, -- sessions with an open client reassembly
	ServerHandshake: any, -- server job queue, static key pair, closing flag and cooldowns
	Client: ClientSession?,
	Tab: Tab?, -- client only
	GroupKey: any,
	Lifecycle: any,
	Gate: any,
	Sched: any,
	Rpc: any,
	Groups: any,
	Values: any,
	Use: any,
	Near: any,
	Debug: any,
	Tickets: any, -- state created by the first Net.Server.Issue
	-- SignetTest yields for a wait that cancel can undo. It raises an error if nothing
	-- can end the wait.
	Watched: ((what: string, cancel: () -> ()) -> ...any)?,
}

export type DefineState = {
	Record: DefineRecord,
	Runtime: Runtime,
	Members: { MemberState }, -- same order as Record.Members
	-- Zero means no allocated block.
	C2SHotBase: number,
	C2SColdBase: number,
	S2CHotBase: number,
	S2CColdBase: number,

	Slot: number?, -- session manifest slot or nil when absent
	-- The client records sending DEFINE_ACK here. The server tracks replies per session
	-- in ServerSession.Acks.
	Acked: boolean,
	Fits: boolean, -- matching client and server hashes at Slot
	Mismatch: boolean, -- hash mismatch that makes every face of this define raise
	-- Sends wait after a Studio reload changes local types until a matching entry
	-- arrives.
	Ahead: boolean?,
	Live: boolean,
	LiveEpoch: number,
	LiveBSeq: number,
	LiveVSeq: number,
}

export type Listener = {
	Callback: (...any) -> (),
	Once: boolean,
	Connected: boolean,
}

export type GuardEntry = {
	Fn: (...any) -> any,
	Connected: boolean,
	Undo: (() -> ())?, -- takes back what the guard used for the event being checked
}

export type MemberState = {
	Record: MemberRecord,
	Define: DefineState,
	Runtime: Runtime,
	FullName: string,
	-- The server allocates IDs. Clients derive them from manifest block starts.
	GlobalC2S: number?,
	GlobalS2C: number?,

	Listeners: { Listener },
	Guards: { GuardEntry },
	Subscribed: boolean, -- first On, Once, Wait or Iter drains the pre-listener queue
	Yielded: boolean, -- a listener of this member has yielded before
	PreQueue: any?,
	IterQueue: any?,
	Waiters: { thread },

	Handler: ((...any) -> ...any)?,
	-- Every C2S record of a server-marked decoy causes a strike.
	Decoy: boolean,
	-- Track Latest sequences by lane and key and Unordered numbers by peer.
	LatestRx: any?,
	RateBucket: Bucket?,
	SendPlan: any?,
	Fast: ((...any) -> boolean | string)?,
	-- Sched/Fanout arms the FireAll plan used by Schema/Faces. A disarmed face has no
	-- plan.
	FastAll: any?,
	Air: any?, -- the FireAll face's lone broadcast (Stream.Air)
	-- Studio uses the start and unicast FireAll count of this one-second window for the
	-- FIREALL_UNICAST_RATE advisory in Features/Stats.
	FireAllWindow: number?,
	FireAllCount: number?,

	Value: ValueState?,

	Stats: MemberStats,
	Warned: { [string]: boolean },

	Lazy: { [string]: any }?, -- server face verbs built on first use in Schema/Faces
}

-- Sched/Fanout rebuilds the member's send plan when ms.Record changes. Cached wire IDs
-- also depend on the salt table and global ID.
export type SendPlan = {
	Runtime: Runtime,
	Record: MemberRecord,
	Member: MemberState,
	Codec: CompiledCodec,
	Prio: number,
	Lane: Lane,
	Direct: boolean, -- direct append for sends other than Latest or Chunk
	Flat: boolean, -- no converter runs during encoding
	-- The target stream is Rel, Bulk or Dgram. A missing Bulk stream falls back to Rel.
	Target: string,
	Broadcast: boolean,
	UnicastAll: boolean,
	VAll: boolean,
	-- Stage B records for draining sessions and hold queues when QueueBeforeReady is
	-- set and Lazy is off.
	Stage: boolean,
	Latest: boolean, -- Latest charged per flush instead of per Fire
	Call: boolean,
	RateLimit: { PerSecond: number, Burst: number }?,
	Cost: number,
	-- Epoch salt tables are replaced, never remapped.
	BIds: SaltTables?,
	BGlobal: number,
	BWire: number,
	BHead: number, -- Stream.BroadcastPlan
	BWindow: number,
	BBytes: number,
	Append: ((...any) -> ...any)?,
	-- The first long FireAllEach looks up a plan in Codec/Rows. False means this member
	-- cannot use rows.
	Rows: any,
}

-- Each record holds one encoded value or one delta update. Records without references
-- or generic charges omit those fields.
export type ValueRecord = {
	Buf: buffer,
	N: number,
	Refs: { any }?,
	RefN: number?,
	Gen: number?, -- generic budget bytes charged on decode
	Same: boolean?, -- unchanged delta update that needs no delivery
}

export type ValueState = {
	Everyone: any, -- receiver's value for everyone or the default
	EveryoneEnc: ValueRecord?, -- bytes encoded at Set for everyone
	-- Enc holds the encoded value. Delta values keep a Line of images instead. Until
	-- allows reads for Caps.LeaveReadSeconds after retaining a departed player's value.
	PerPlayer: { [PlayerRef]: { Value: any, Enc: ValueRecord?, Line: any?, Until: number? } },
	PerGroup: { [any]: { Value: any, Enc: ValueRecord?, Line: any?, Stamp: number } },
	Current: any,
	Observers: { Listener },
}

-- Frames and sessions ---------------------------------------------------------
export type FrameProfile = {
	Mode: number,
	TagBytes: number,
	-- In hybrid mode Blake3 signs B and V frames and payloads of at least
	-- Const.Wire.Blake3MinPayload bytes. All selects Blake3 for every signed frame.
	Blake3: boolean | "All",
}

export type TxState = {
	-- The 32-byte lane subkey is unused in Mode Off. Frame.Hide shows a decoy for
	-- client-to-server keys on the client.
	Key: buffer,
	LaneId: number, -- lane ID bound into the nonce
	-- Keep the full sequence number last sealed. The first frame uses 1 unless
	-- Plain.GoOn continues a sequence.
	Seq: number,
}

export type RxState = {
	Key: buffer,
	LaneId: number,
	-- Reliable lanes keep the last accepted full sequence number. In Off mode the R
	-- lane counts accepted frames for Phase timing.
	Last: number,
	-- A client on B keeps the installed bStart until a replay there skips the gap
	-- windows once.
	Skip: number?,
	Highest: number, -- highest full sequence accepted on an unreliable lane
	From: number?, -- nonzero starting point for Highest from Plain.GoOn
	Ring: { number }, -- last 64 accepted sequence slots for an unreliable lane
	Window: number,
	-- Gate's phasePoint tracks timing on the server's R lane in Phase mode. PhaseAsk
	-- holds the requesting frame's sequence. False means no request and nil means the
	-- server has yet to invite one.
	PhaseAsk: (number | boolean)?,
	-- Multiply the server frame of the last client arrival by 256 and add the count of
	-- double arrivals since the last PHASE.
	PhaseAt: number?,
	PhaseToken: number?, -- request token echoed by PHASE in Off mode
}

export type SessionKeys = {
	C2S_R: buffer, -- 32-byte subkey from HChaCha20(master, label)
	-- Frame.Decoy replaces both client-to-server fields on the client after key
	-- installation.
	C2S_U: buffer,
	S2C_R: buffer,
	S2C_U: buffer,
	S2C_H: buffer, -- key for sealing the WELCOME body
	IdsC2S: buffer, -- sixteen bytes for Feistel keys K1 through K4 in Wire/Ids
	IdsS2C: buffer,
	Master: buffer?,
}

export type GroupKeys = {
	Epoch: number,
	G: buffer, -- 32 random bytes
	B: buffer, -- HChaCha20(G, "grp/B")
	V: buffer, -- HChaCha20(G, "grp/V")
	Perm: buffer, -- sixteen bytes for broadcast ID keys from HChaCha20(G, "grp/perm")
}

export type SaltTables = {
	Identity: boolean, -- identical global and wire IDs with SaltIds disabled or Mode Off
	Keys: { number },
	Enc: { [number]: number },
	Dec: { [number]: number },
	-- Decode caches only these global IDs. Server sessions use the registry map.
	Known: { [number]: MemberState }?,
}

export type Drbg = { Key: buffer, Counter: number, Pool: buffer, PoolLeft: number }

-- The engine resumes a key exchange by reading only Done and Result. Private holds the
-- remaining state.
export type X25519Job = { Done: boolean, Result: buffer?, Private: any }

export type ServerSessionState = "Connecting" | "Keyx" | "Await" | "Est" | "Quarantined" | "Closed"
export type ClientSessionState = "Init" | "Hello" | "Deriving" | "Keyed" | "Ready" | "Rejected"

export type Bucket = {
	Tokens: number,
	Last: number,
	-- The token rate per second includes the refill factor, 1.1 on the server and 0.9
	-- on the client mirror.
	Rate: number,
	Cap: number,
	Floor: number, -- minimum tokens, zero or negative burst for server sends
	Credit: number,
	CreditUntil: number,
	Spilled: number, -- excess refill since the last credit
}

export type LatestSlot = {
	Member: MemberState,
	Key: any?, -- LatestKey value, nil for whole-event slots
	Buf: buffer,
	Len: number,
	Refs: { any },
	RefN: number,
	Prio: number,
	Frame: number, -- last write frame for excluding stale slots from resends
	-- Sched/Datagram uses this record's generic charge to keep each datagram within the
	-- ceiling.
	Gen: number,
	SentAt: number, -- FrameNow at the last send for Refresh
	-- When Buf holds the last sent record, skip byte-identical sends within Refresh.
	Sent: boolean,
	Refresh: number, -- server Refresh option or zero
	-- Count Refresh resends since the last Fire that went out, up to
	-- Caps.RefreshResends.
	Resends: number,
}

-- A new key resets this part of a player's connection, including keys, sequences, IDs
-- and acknowledgements.
export type ServerSession = {
	Player: PlayerRef,
	State: ServerSessionState,
	Generation: number, -- key installation count recorded on backlog entries
	CreatedAt: number,

	ClientPub: buffer?,
	ClientPubKey: string?, -- ClientPub bytes as a string for duplicate checks
	ClientNonce: buffer?,
	ServerNonce: buffer?,
	Job: X25519Job?,
	-- A same-key retry can resend the cached WELCOME at most once every two seconds.
	WelcomeBytes: buffer?,
	WelcomeFiredAt: number,
	ConfirmDeadline: number,
	HelloDeadline: number,
	RehelloPending: number?, -- deferred reason for the control lane once TxR exists

	Keys: SessionKeys?,
	PrevKeys: SessionKeys?, -- two seconds of grace after a key change
	PrevUntil: number,
	TxR: TxState?,
	TxU: TxState?,
	RxR: RxState?,
	RxU: RxState?,
	-- Count R frames dropped unchecked under these keys since the gate last checked or
	-- queued one.
	RSkipped: number,
	PrevRxR: RxState?,
	PrevRxU: RxState?,
	IdsC2S: SaltTables?,
	IdsS2C: SaltTables?,

	Manifest: { DefineState }, -- visible defines in manifest slot order starting at one
	SlotOf: { [DefineState]: number },
	ManifestCtr: number,
	KManifest: buffer?,
	Acks: { [number]: number }, -- one reply per slot, zero for a match or one for a mismatch
	NotRequired: { [DefineState]: boolean }, -- mismatch or no acknowledgement after 30 seconds

	-- Revoked records stay silent until the define is granted again.
	RevokedAt: { [DefineState]: number },
	DrainComplete: boolean, -- set after the final startup REKEY and cleared by a new client key

	Lossy: boolean,
	LossyUntil: number,
	-- The gate charges a frame's heap bucket before it decodes: the frame's length
	-- times the largest Amp of any acknowledged client-to-server member.
	AmpMax: number,
	-- The gate adds the reference count times the largest RefAmp among those members.
	-- Zero means no extra heap charge.
	RefAmpMax: number,
	EstAt: number,
	ReadyFired: boolean,

	Ctrl: Stream, -- unbudgeted P0 controls sent first
	-- The P1 and P2 reliable queue also holds startup records in order with canonical
	-- IDs until Ready.
	Rel: Stream,
	Bulk: Stream,
	Dgram: Stream,
	Latest: { [any]: LatestSlot },
	Bucket: Bucket, -- main server byte bucket with a floor of -OutboundBurst
	Reserve: Bucket, -- unicast floor
	BacklogBytes: number,

	RpcOut: { [number]: PendingCall },
	NextCorr: number,
	-- Reassembly memory is charged until completion, expiry, or a new key.
	Reasm: Reassembly?,
	FragRest: number, -- remaining bytes of an abandoned client record
}

-- Player state ----------------------------------------------------------------
-- This state survives key changes for as long as the player stays.
export type PlayerState = {
	Player: PlayerRef,
	UserId: number,

	-- Gate/Bank stores seven token buckets and Gate.OnR's session data in the array
	-- part.
	Uncharged: number, -- allowance without event tokens at UnchargedAt in Wire/Records
	UnchargedAt: number,
	PerMember: { [MemberState]: Bucket },
	SustainedOver: { [string]: { Window: number?, Count: number, Run: number, RunEnd: number?, Rate: number } },
	RefMismatchLast: number?,
	RefMismatchBefore: number?,
	-- Start counting on the first reliable frame lost to a full backlog. The bucket
	-- limits further losses before they count as flooding.
	LostFrames: Bucket?,
	LastRAt: number, -- previous R arrival for gap credit when frames bunch up
	-- Wire/Records gives new member buckets the total credit from gaps that still
	-- qualify.
	Gap: number,
	GapAt: number,

	ScoreHigh: number, -- High and Critical points without decay
	ScoreLow: number, -- Low points capped at 24 and decaying by one per ten seconds
	LowAt: number, -- last lazy decay time
	-- Track the last Low point per kind. ImpossibleKinds also count distinct seconds
	-- here.
	LowAccrual: { [string]: number },
	-- StatsFor counts Low, High and Critical strikes by kind. Info reports do not
	-- count.
	Strikes: { [string]: number },
	Quarantined: boolean,
	Folds: { [string]: FoldState }, -- report folding state by kind

	RpcInFlight: number,
	RpcPerMember: { [MemberState]: number },
	RpcIn: { [number]: InboundCall }, -- incoming client calls by correlation ID
	Zombies: number,
	Idempotency: { [string]: IdemRecord }, -- key = memberFullName .. "\0" .. key
	IdemBytes: number,
	IdemCount: number,
	SuspendedListeners: number,
	-- Weak keys let Stats.CountSuspended check the counted runners without keeping them
	-- alive.
	SuspendedThreads: { [thread]: boolean }?,
	PreListenerCount: number,
	IterCount: number,

	Holds: { [DefineState]: HoldQueue },
	HoldBytes: number,
	StartupDropped: number,
	Drops: { [string]: { any } }?, -- repeated reason, count and last drop time by path

	Inbound: InboundBacklog,
	InboundLost: number,
	LastRehelloAt: number,

	Rekeys: number,
	-- After ClientRekeysPerPlayer is spent, accept another client key change from this
	-- time.
	RekeyFreeAt: number,
	LastNewKeyAt: number, -- start of the five-second cooldown
	ExpectRehello: boolean, -- next new-key HELLO answers REHELLO without a charge
	BudgetOverride: number?,
	-- This counts bytes retained in structures that client traffic can grow.
	Memory: number,
	-- Report the last completed window's rates while the current window is under one
	-- second.
	BytesIn: number,
	BytesOut: number,
	MeterAt: number,
	MeterIn: number,
	MeterOut: number,
	MeterRateIn: number?, -- nil until the first window closes
	MeterRateOut: number?,

	CpuMember: { [MemberState]: Bucket }?, -- members with their own HandlerCpu option
	-- Frames wait in the backlog until the CPU debt clears. A value of -math.huge means
	-- no hold has occurred.
	CpuUntil: number,
	CpuBy: MemberState?, -- member budget behind CpuUntil or nil for Server.HandlerCpu
	CpuHeld: number, -- seconds held for CPU debt before the current hold in Shield.Held
	CpuHeldFrom: number, -- current or last hold start, math.huge before the first hold
	-- Shield.Shedding uses CpuHeld at the start of this sequence of consecutive holds.
	CpuChainHeld: number,
}

export type ClientSession = {
	State: ClientSessionState,
	Attempt: number,
	NextHelloAt: number,
	Secret: buffer?, -- X25519 secret or nil for server-random exchange
	Pub: buffer?,
	Nonce: buffer?,
	KeygenJob: X25519Job?,
	ExchangeJob: X25519Job?,
	WelcomeFailures: number, -- failures on this key before replacing it on the third
	Keys: SessionKeys?,
	TxR: TxState?,
	TxU: TxState?,
	RxR: RxState?,
	RxU: RxState?,
	IdsC2S: SaltTables?,
	IdsS2C: SaltTables?,
	Manifest: { any }, -- parsed manifest entries in slot order
	Limits: ResolvedLimits?,
	Ctrl: Stream,
	Rel: Stream,
	Dgram: Stream,
	Latest: { [any]: LatestSlot },
	Startup: Stream, -- canonical IDs before Keyed, up to 128 events or 16 KB
	-- Records waiting for server registration or a grant share the startup limits.
	Hold: Stream,
	-- The first PHASE starts Sched/Phase on rt.Tab.
	Phase: PhaseState?,
	WantFlush: boolean, -- Net.Flush request for the next allowed slot
	-- Keep the sealed R frame and its references in table.pack if the transport raises.
	Unsent: { [any]: any }?,
	RpcOut: { [number]: PendingCall },
	NextCorr: number,
	Reasm: Reassembly?,
	Rejected: string?,
	HandshakeSeconds: number,
	Rekeyed: boolean,
	-- Mirror WELCOME limits at 0.9 times the rate. RFrames keeps the full RelFps rate
	-- and survives key changes.
	Mirror: { RBytes: Bucket, UBytes: Bucket, Heap: Bucket, Events: Bucket, RFrames: Bucket }?,
}

-- Sched/Tab names the slots in the client's send array. Sched/Phase uses part of that
-- same array.
export type Tab = { any }
export type PhaseState = Tab

export type HoldQueue = {
	Define: DefineState,
	Records: Stream, -- records in fire order with canonical IDs including B copies
	Bytes: number,
	CreatedAt: number,
}

export type BacklogEntry = {
	Lane: Lane,
	Frame: buffer,
	Refs: { any },
	RefCount: number,
	-- A backlog entry keeps ServerSession.Generation at arrival. Older generations are
	-- dropped silently.
	Generation: number,
	At: number,
	-- Frame.Check uses the number of unchecked drops before this frame to interpret its
	-- seq8.
	Skipped: number,
	Held: number, -- player's Shield.Held at arrival for measuring CPU delay
}

export type InboundBacklog = {
	Entries: { BacklogEntry },
	Head: number,
	Count: number,
	Bytes: number,
}

export type Reassembly = {
	-- The first chunk declares the total bytes. The server tracks this memory charge in
	-- _Charged.
	Total: number,
	Got: number,
	Buf: buffer,
	LastChunkAt: number, -- last client chunk time for Defaults.Caps.FragIdleSeconds
	Lane: Lane,
}

-- Calls and statistics --------------------------------------------------------
export type PendingCall = {
	Corr: number,
	Member: MemberState,
	Player: PlayerRef?,
	Thread: thread?, -- suspended Invoke or Try caller resumed by Scheduler.Spawn
	Deadline: number, -- Clock.Now() deadline including timeout and ping allowance
	Queued: boolean,
	Settled: boolean,
	Status: number?,
	Value: any,
	Error: Types.CallError?,
	Detail: string?,
	Cancel: Types.CancelToken?,
	Key: string?,
	SentAt: number,
}

-- The server handles a client request here and the client handles a server request.
export type InboundCall = {
	Corr: number,
	Member: MemberState,
	Player: PlayerRef?, -- set on parked placeholders only
	Deadline: number,
	-- The handler sees this CallContext change in place. Rpc clears it while the record
	-- is on the free list.
	Context: { Deadline: number, Cancelled: boolean },
	Thread: thread?,
	-- The watchdog frees the slot but the thread still counts towards the zombie limit.
	Zombie: boolean,
	IdemKey: string?,
}

export type IdemRecord = {
	State: "Running" | "Done",
	Member: MemberState,
	Key: string,
	Status: number?,
	Body: buffer?, -- encoded reply bytes combined with Refs to replay RPC_RES
	Len: number,
	-- Sched/Stream.AddCharge restores the stored body's generic charge when replaying
	-- RPC_RES.
	Gen: number?,
	Refs: { any }?,
	-- Up to 32 parked duplicates count towards the limits on calls in flight.
	Waiters: { InboundCall },
	Expires: number,
	Bytes: number,
}

export type MemberStats = {
	Sent: number,
	Received: number,
	BytesOut: number,
	BytesIn: number,
	-- Dropped uses Types.DroppedStats field names. Members share a frozen table of
	-- zeros until their first drop.
	Dropped: { [string]: number },
	-- Call members have their own counters named by Types.RpcStats. Other members share
	-- a frozen table of zeros.
	Rpc: { [string]: number },
	-- Keep the last 32 drops with time, reason and optional UserId. Never retain a
	-- Player.
	Why: { any },
	WhyHead: number,
	FireAllFrames: number,
}

export type StatsStore = {
	Members: { [string]: MemberStats }, -- MemberState.Stats by FullName
	-- Const.SecurityCounters uses fixed flat keys, including lane names such as
	-- GateDrops.R.
	Security: { [string]: number },
	Lanes: { [string]: { FramesIn: number, FramesOut: number, BytesIn: number, BytesOut: number } },
	-- Features/Stats samples FlushMs, DecodeMs and GcKb for percentiles. Each sampler
	-- keeps 1,024 f32 values, a count and the next byte offset.
	Samples: { [string]: any },
}

export type FoldState = {
	WindowStart: number,
	Pending: number,
	LastReportAt: number,
}

-- Group methods use colon calls. Only Name is public among the fields.
export type GroupObject = {
	Name: string,
	_Runtime: Runtime,
	_Members: { [PlayerRef]: boolean },
	_List: { PlayerRef }?, -- cached member list (invalidated on change)
	_Destroyed: boolean,
}

export type LogRecord = Types.LogRecord

return nil
