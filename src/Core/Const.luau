--!strict
-- Changing the byte layout requires a new protocol version.

local Const = {}

-- Lane IDs are part of the ChaCha nonce.
Const.Lanes = table.freeze({ "H", "R", "B", "U", "V" })
Const.LaneId = table.freeze({ R = 1, U = 2, H = 3, B = 4, V = 5 })
Const.Unreliable = table.freeze({ H = false, R = false, B = false, U = true, V = true })
Const.Broadcast = table.freeze({ H = false, R = false, B = true, U = false, V = true })
Const.RemoteClass = table.freeze({
	H = "RemoteEvent",
	R = "RemoteEvent",
	B = "RemoteEvent",
	U = "UnreliableRemoteEvent",
	V = "UnreliableRemoteEvent",
})

-- Integrity signs plaintext. Off sends plaintext without a tag. Mode values 2 and 3 are
-- invalid.
Const.Mode = table.freeze({ Off = 0, Integrity = 1 })
Const.ProfileBits = table.freeze({
	ModeMask = 3, -- bits 0 and 1
	Tag8 = 8, -- bit 3 for an eight-byte tag
	SaltIds = 16, -- bit 4
	-- In Integrity mode, bit 5 selects the hybrid MAC. Security/Blake3Mac signs B and V
	-- frames and large payloads.
	Blake3 = 32,
	-- In Integrity mode, bit 6 omits server-to-client tags for Profile.ServerToClient
	-- set to Unsigned.
	PlainS2C = 64,
	-- With bit 5 set, bit 7 selects Blake3 for every signed frame when Profile.Mac is
	-- Blake3.
	Blake3All = 128,
	ReservedMask = 0x04, -- bit 2 must be zero
})

--- Startup can build a profile here without loading the handshake or crypto modules.
function Const.ProfileByte(profile: {
	Mode: number,
	TagBytes: number,
	SaltIds: boolean,
	Blake3: boolean | "All",
	PlainS2C: boolean,
}): number
	local bits = Const.ProfileBits
	local mode = profile.Mode
	if mode == Const.Mode.Off then
		return Const.Mode.Off
	end
	local byte = mode
	if profile.TagBytes == 8 then
		byte += bits.Tag8
	end
	if profile.SaltIds then
		byte += bits.SaltIds
	end
	if profile.Blake3 then
		byte += bits.Blake3
	end
	if profile.Blake3 == "All" then
		byte += bits.Blake3All
	end
	if profile.PlainS2C then
		byte += bits.PlainS2C
	end
	return byte
end

Const.Msg = table.freeze({ Hello = 1, Welcome = 2, Reject = 3 })
-- HELLO carries self-test flags in byte 2 and capabilities in byte 3. Bytes 4 through 9
-- must stay zero.
Const.HelloLength = 50
Const.HelloCaps = table.freeze({ Blake3 = 1 }) -- bit 0 for a passed Blake3 self-test
-- HELLO byte 2 lets the server read the self-test flags before loading crypto.
Const.SelfTestFlags = table.freeze({
	MacFallback = 1,
	NoMac = 2,
	X25519Failed = 4, -- requires server-random key exchange
	NotNearest = 8,
	FusedMod = 16,
	FlushToZero = 32,
	SaturatingU32 = 64,
	ArxFailed = 128,
})
Const.WelcomeHeaderLength = 52 -- msg, profile, serverPub 32, serverNonce 16, seq16
Const.WelcomeLimitsLength = 46
Const.RejectLength = 3
-- Reason 2 is reserved. Reason 4 means the device cannot seal frames.
Const.RejectReason = table.freeze({ Version = 1, Closing = 3, Crypto = 4 })
-- WELCOME body byte 0 must stay zero. CONFIRM accepts only bit 1 to report a MAC kernel
-- switch.
Const.ConfirmFlags = table.freeze({ MacSwitched = 2 })
Const.ConfirmNonceBytes = 8
Const.TranscriptLabel = "SGN1"
Const.TranscriptLength = 102
Const.NonceWord2 = 0x4E455453 -- "NETS"
Const.ChaChaRounds = 8

-- Changing a KDF label changes the protocol. Each label takes 16 bytes of zero-padded
-- ASCII.
Const.Kdf = table.freeze({
	C2S_R = "c2s/R",
	C2S_U = "c2s/U",
	S2C_R = "s2c/R",
	S2C_U = "s2c/U",
	S2C_H = "s2c/H",
	IdsC2S = "ids/c2s",
	IdsS2C = "ids/s2c",
	Manifest = "manifest", -- followed by a u8 counter
	GroupB = "grp/B",
	GroupV = "grp/V",
	GroupPerm = "grp/perm",
	Blake3 = "blake3",
	Decoy = "decoy",
})

-- Control records -------------------------------------------------------------
Const.Ctrl = table.freeze({
	Confirm = 1,
	Rekey = 2,
	RpcRes = 3,
	Frag = 4,
	-- Control number 5 is reserved and must stay unused.
	RpcCancel = 6,
	Defines = 7,
	DefineAck = 8,
	Live = 9,
	Rehello = 10,
	Quarantined = 11,
	Limits = 12, -- reserved and never sent
	Revoke = 13, -- manifest slots withdrawn by Net.Server.Revoke on the server
	-- A BATCH on R or inside a V broadcast starts with [id][u8 count] followed by at
	-- least two bodies of that member.
	Batch = 14,
	RpcErr = 15, -- failed call reply, with RPC_RES reserved for success
	-- A client that cannot open reliable server frames names the lane in one byte to
	-- request fresh keys before HELLO.
	Resync = 16,
	-- The server reports when a client R frame arrived as [u8 seq8][u24 time in tenths
	-- of a millisecond][u8 doubles].
	Phase = 17,
	-- The client asks for a PHASE with an empty body. Off frames on R have no sequence
	-- number, so they supply a u8 token instead.
	PhaseAsk = 18,
	-- On V, ROWS counts increasing integer keys in a batch of Latest records. See
	-- Codec/RowKey.
	Rows = 20,
	-- On R, a RUN stores an ID and fixed-size bodies through the frame end. Wire/Planes
	-- needs no count.
	Run = 19,
})
-- Any other control from a client is a High BadControl violation.
Const.CtrlC2S = table.freeze({
	[1] = true,
	[3] = true,
	[4] = true,
	[6] = true,
	[8] = true,
	[14] = true,
	[15] = true,
	[16] = true,
	[18] = true,
	[19] = true,
})
Const.RekeyBodyLength = 41 -- u8 epoch, 32-byte key, u32 bStart, u32 vStart
-- The Refs flag adds a u8 count of the Instances carried with the last fragment.
Const.FragFlags = table.freeze({ First = 1, Last = 2, Refs = 4 })
Const.Rehello = table.freeze({ InboundOverflow = 1, Unquarantine = 2, FlushError = 3, Crypto = 4, Redefined = 5 })

Const.Ids = table.freeze({
	HotMin = 1,
	HotMax = 127,
	HotCount = 127,
	HotReserve = 32, -- final hot IDs reserved for members marked Hot
	ColdMin = 128,
	ColdMax = 16383,
	ColdCount = 16256,
	FeistelRounds = 4,
	FeistelMul = 40503,
})

Const.Rpc = table.freeze({
	Ok = 0,
	Error = 1,
	Busy = 2,
	NoHandler = 3,
	Rate = 4,
	Rejected = 5,
	Closing = 6,
	-- Statuses from 16 onward are local to the caller.
	Timeout = 16,
	Cancelled = 17,
	Disconnected = 18,
	BadResponse = 19,
})
Const.RpcError = table.freeze({
	[1] = "HandlerError",
	[2] = "Busy",
	[3] = "NoHandler",
	[4] = "RateLimited",
	[5] = "Rejected",
	[6] = "Disconnected",
	[16] = "Timeout",
	[17] = "Cancelled",
	[18] = "Disconnected",
	[19] = "BadResponse",
})
Const.InvokeResult = table.freeze({ Ok = 0, Failed = 1, Programming = 2 })

Const.Prio = table.freeze({ High = 1, Normal = 2, Low = 3, Bulk = 4 })

-- The Actor bridge accepts scalar Latest keys that BindableEvent preserves.
Const.ActorBridge = table.freeze({
	Version = 1,
	MaxRecords = 16384,
	Keys = table.freeze({ number = true, string = true, boolean = true, EnumItem = true, Instance = true }) :: {
		[string]: boolean,
	},
})

-- Wire limits -----------------------------------------------------------------
Const.Wire = table.freeze({
	-- The gate caps reliable client frames at this byte count. Both receivers use it to
	-- set their generic ceiling.
	MaxRelFrame = 16384,
	-- Reliable R and B frames use Server.OutboundBurst in bytes, with a floor of 16 KB
	-- and this upper limit.
	MaxS2CFrame = 65536,
	-- Roblox's 1,000-byte unreliable limit includes argument encoding. Reserve 40 bytes
	-- for it.
	MaxDatagram = 960,
	-- With an eight-byte tag, the define must fit a two-byte ID, the maximum body and
	-- six bytes per reference in the remaining 950 bytes.
	DatagramCheckU = 950,
	DatagramCheckV = 949, -- bytes including broadcast length and reference count
	RefReserve = 6, -- bytes the engine takes per Instance ref
	FragReserveR = 9,
	FragMinChunk = 64,
	RefsC2S = 64,
	RefsS2C = 255,
	EventsPerC2SFrame = 256,
	-- Allow C2SMaxSize plus two bytes for the ID, four for correlation and 65 for an
	-- idempotency key.
	ReassemblyC2S = 65607,
	ReassemblyS2C = 4194304,
	C2SMaxSize = 65536, -- client event byte limit checked at definition
	C2SUploadSize = 16384, -- client events above this many bytes need Upload or stricter
	C2SMaxRetained = 262144,
	AmpError = 256,
	AmpWarn = 64,
	-- Ignore small values whose amplification comes mostly from unavoidable table
	-- overhead.
	AmpWarnRetained = 4096,
	-- The generic ceiling is the larger of 4096 bytes and 16 times MaxRelFrame, or
	-- 262144 bytes.
	GenericCeilingMin = 4096,
	UnknownDepth = 16,
	SendDepth = 16, -- synchronous converter and outbound middleware recursion
	LengthGroups = 4, -- lengths and counts up to 2^28 - 1
	BroadcastAutoMax = 256, -- largest MaxSize in bytes for automatic unicast copies
	ReplayWindow = 64,
	-- A new handshake skips more unsigned datagram numbers than can still be in flight.
	UnsignedGap = 2048,
	EpochMax = 127, -- group key epochs 1..127
	SingleRecord = 0x80, -- bit 7 of the B epoch byte for one [id][body] without lenRefs
	BatchMax = 255, -- records in one BATCH (a u8 count)
	-- Wire/Planes splits a RUN into byte planes only with at least this many bodies of
	-- two or more bytes and at least PlanesMin bytes in total.
	PlanesRun = 8,
	PlanesMin = 64,
	CorrPool = 127, -- one-byte correlation IDs on the free list before larger IDs
	-- The hybrid MAC uses Blake3 for signed R and U payloads at or above this byte
	-- count and for every signed B or V frame.
	Blake3MinPayload = 512,
	BindTagBytes = 2,
	MaxArgs = 8, -- tuple arity
	MaxCallArgs = 7,
	NamespaceDepth = 8,
	EnumMax = 65535,
	LiteralMax = 256,
	VariantMax = 256,
	TimestampModulo = 16777216, -- milliseconds modulo 2^24
	BudgetUnits = 150,
})

Const.DefaultMax = table.freeze({
	String = 256,
	Buffer = 1024,
	Array = 256,
	Map = 64,
	Set = 64,
	Unknown = 1024,
})

-- Codec statuses --------------------------------------------------------------
Const.Status = table.freeze({
	Ok = 0,
	Truncated = 1,
	VarIntTooLong = 2,
	CountOverMax = 3,
	CountOverRemaining = 4,
	UnknownId = 5,
	WrongDirection = 6,
	WrongLane = 7,
	WrongKind = 8,
	NotAcked = 9,
	BadControl = 10,
	BadTag = 11, -- CFrame tag >= 28, variant/enum tag outside the header range, bad selector
	NestedFrag = 12,
	LeftoverRefs = 13,
	TooManyEvents = 14,
	Malformed = 15, -- bad FRAG framing, bad broadcast lenRefs
	Frag = 16, -- continuation without a reassembly (outside the silent windows)
	RefsShort = 17, -- an Instance field with no vararg left
	Reassembly = 18, -- reassembled bytes do not parse as exactly one record
	-- An Await session expects CONFIRM as the first sealed record. Missing state stays
	-- silent while the session is Lossy.
	NoConfirm = 19,
	-- The generic decode budget is exhausted.
	DecodeBudget = 20,
	-- These statuses report errors in decoded values.
	NonFinite = 30,
	Range = 31,
	String = 32,
	InstanceType = 33, -- wrong class, a service, or a non-Instance in a ref slot
	BadEnum = 34,
	Padding = 35, -- non-zero padding or unpacked text that qualifies for packing
	DuplicateKey = 36,
	CustomInvalid = 37,
	IdempotencyKey = 38, -- idempotency key outside 1 to 64 bytes or invalid UTF-8
	DeltaBase = 39, -- server delta based on a different client version
	-- A yield in t.Wrap FromWire or t.Custom Validate is a game error. No player
	-- receives a strike.
	CustomYielded = 40,
	-- Treat a t.Wrap FromWire error or an unpredictable t.Refine refusal as a failed
	-- Guard.
	WrapRaised = 41,
	-- A timestamp clamp or converter can merge distinct keys on receipt. This carries
	-- no strike.
	KeysMerged = 42,
	-- Races can occur even when the sender follows the protocol.
	InstanceMissing = 50,
	InstanceGone = 51,
	RefMismatch = 52,
	EnumSkew = 53,
	InstancePolicy = 60,
	EncodeFail = 70, -- send failure explained by CompiledCodec.Explain
	EncodeTooLarge = 71, -- record larger than any frame can carry (refs) or than the stream cap
	-- Sched/Stream refuses excessive nesting before encoding. This status never travels
	-- on the wire.
	EncodeNested = 72, -- more than 16 nested encodes from repeated sends
	-- Settle releases an encode's slot if it yields. The resumed encode is dropped.
	EncodeYielded = 74,
})

function Const.StatusClass(status: number): "Ok" | "Structural" | "Budget" | "Value" | "Race" | "Policy" | "Encode"
	if status == 0 then
		return "Ok"
	elseif status < 20 then
		return "Structural"
	elseif status < 30 then
		return "Budget"
	elseif status < 50 then
		return "Value"
	elseif status < 60 then
		return "Race"
	elseif status < 70 then
		return "Policy"
	end
	return "Encode"
end

-- Client-to-server strikes use these public violation kinds. Race statuses have no
-- direct mapping. The server checks repeated reference mismatches separately.
Const.StatusViolation = table.freeze({
	[1] = "Malformed",
	[2] = "Malformed",
	[3] = "Malformed",
	[4] = "Malformed",
	[5] = "UnknownId",
	[6] = "Direction",
	[7] = "Channel",
	[8] = "Direction",
	[9] = "UnknownId",
	[10] = "BadControl",
	[11] = "Malformed",
	[12] = "Frag",
	[13] = "Malformed",
	[14] = "TooManyEvents",
	[15] = "Malformed",
	[16] = "Frag",
	[17] = "Malformed",
	[18] = "Frag",
	[19] = "NoConfirm",
	[20] = "DecodeBudget",
	[30] = "NonFinite",
	[31] = "Range",
	[32] = "String",
	[33] = "InstanceType",
	[34] = "Range",
	[35] = "Malformed",
	[36] = "Range",
	[37] = "Range",
	[38] = "Range",
	[41] = "Guard",
	[60] = "InstancePolicy",
})

Const.Frame = table.freeze({ Ok = 0, Short = 1, Replay = 2, Old = 3, Duplicate = 4, Mac = 5 })
Const.Gate = table.freeze({
	Accept = 0, -- passed every check and reached decode and dispatch
	Silent = 1,
	Deferred = 2,
	Strike = 3,
})

-- Violations ------------------------------------------------------------------
Const.Points = table.freeze({ Info = 0, Low = 1, High = 8, Critical = 32 })
Const.Violation = table.freeze({
	QuarantineAt = 32,
	LowCap = 24, -- low points alone never quarantine
	LowDecaySeconds = 10, -- 1 low point per 10 s, lazily
	LowAccrualSeconds = 1, -- at most 1 low point per kind per second
	RepeatSeconds = 5, -- High on every fifth distinct second with an impossible kind
	SustainedFactor = 2,
	SustainedSeconds = 5, -- seconds above twice the rate limit
	FoldSeconds = 1, -- OnViolation folding per (player, kind)
	HookBudgetPerSecond = 50, -- global OnViolation calls per second
	RekeyGraceSeconds = 2,
	-- RefMismatch drops in three distinct seconds less than 30 seconds apart earn a Low
	-- strike.
	RefMismatchWindow = 30,
	SilenceSeconds = 30, -- seconds before late reliable frame loss counts as flooding
})
-- Guard defaults to Info unless GuardStrike is Low. Game uses the severity supplied by
-- the caller.
Const.KindSeverity = table.freeze({
	Hello = "Low",
	PreHandshake = "Low",
	Oversize = "Low",
	FrameRate = "Low",
	HandshakeBudget = "Low",
	EventRate = "Low",
	RpcDuplicate = "Low",
	RpcRate = "Low",
	InstancePolicy = "Low",
	DecodeBudget = "Low",
	RefMismatch = "Low", -- repeated Instance swaps after an initial race without a strike
	Guard = "Info",
	Shape = "High",
	Short = "High",
	Replay = "High",
	Mac = "High",
	BadKey = "High",
	NoConfirm = "High",
	Malformed = "High",
	UnknownId = "High",
	Direction = "High",
	Channel = "High",
	TooManyEvents = "High",
	Frag = "High",
	BadControl = "High",
	NonFinite = "High",
	Range = "High",
	String = "High",
	InstanceType = "High",
	Tripwire = "Critical",
	DecoyKey = "Critical", -- client tag verified with the decoy key taken from the client
	Decoy = "Critical", -- client send to a member marked by Net.Server.MarkDecoy
	Game = "High",
	Ticket = "High", -- forged ticket, or Low for a real ticket with the wrong owner or scope
	TicketReused = "Info", -- spent ticket, possibly from a double click
	RateBypass = "Info", -- traffic the client's limiter should have refused
	-- An authenticated R frame can skip sequence numbers the client sealed but never
	-- sent.
	SeqGap = "Info",
	HandlerCpu = "Info", -- handler CPU budget exhausted, delaying later frames
})
-- These kinds quarantine even under Report policy.
Const.CryptoKinds = table.freeze({
	Mac = true,
	Replay = true,
	BadKey = true,
	Tripwire = true,
	DecoyKey = true,
	Decoy = true,
})
-- Signet checks the HELLO key and respects frame sizes from WELCOME. These Low
-- violations should therefore be impossible for its clients. Each RepeatSeconds
-- distinct seconds with such violations counts as one High.
Const.ImpossibleKinds = table.freeze({ Hello = true, Oversize = true })
-- Missing state carries no strike while the session is Lossy.
Const.MissingStateKinds = table.freeze({ UnknownId = true, NoConfirm = true, Frag = true })

-- Drops -----------------------------------------------------------------------
Const.Drop = table.freeze({
	RateLocal = "RateLocal", -- per-event mirror bucket empty at Fire
	GlobalLocal = "GlobalLocal",
	BytesLocal = "BytesLocal",
	HeapLocal = "HeapLocal", -- datagram dropped for lack of mirrored heap budget
	-- The client startup queue holds 128 records or 16 KB. The server has its own
	-- startup record limit.
	StartupOverflow = "StartupOverflow",
	PreHandshake = "PreHandshake", -- Unreliable or Latest send before Ready
	Rejected = "Rejected", -- client inert after a Reject
	Invalid = "Invalid", -- send-side value failure under OnInvalid = "Drop"
	InstanceMissing = "InstanceMissing",
	InstanceGone = "InstanceGone",
	RefMismatch = "RefMismatch",
	EnumSkew = "EnumSkew",
	LatestOlder = "LatestOlder", -- Latest record no newer than the last applied
	Resimulating = "Resimulating", -- Fire during a Server Authority resimulation
	Rehandshake = "Rehandshake", -- unsent record with IDs from the previous session
	Rate = "Rate", -- per-event token refused at ID lookup
	Value = "Value", -- impossible value from a client (also a strike)
	InstancePolicy = "InstancePolicy",
	Guard = "Guard",
	UseVeto = "UseVeto",
	Suspended = "Suspended",
	PreListener = "PreListener",
	Iter = "Iter",
	-- These drops occur when the server sends.
	Held = "Held",
	HoldExpired = "HoldExpired", -- hold expired after 30 seconds without the define
	NotRequired = "NotRequired", -- unicast record for a define marked NotRequired
	NotGranted = "NotGranted", -- Granted define never granted or since revoked
	LowShed = "LowShed", -- Priority Low record older than LowMaxAge at the head
	-- An unreliable record can run out of datagram space at flush. A waiting Latest key
	-- can also be evicted.
	DgramShed = "DgramShed",
	-- When the median bucket of the established players is in debt, plain V records are
	-- skipped and Latest slots wait.
	BcastShed = "BcastShed",
	BacklogDesync = "BacklogDesync",
	Quarantined = "Quarantined",
	Backpressure = "Backpressure",
	Stale = "Stale", -- Busy reply after the inbound wait exceeded Timeout
	-- A ticket never issued to this player for this scope also carries a strike.
	TicketInvalid = "TicketInvalid",
	TicketReused = "TicketReused", -- spent ticket with an Info violation
	TicketExpired = "TicketExpired", -- expired, voided or forgotten ticket without a strike
})
Const.DropField = table.freeze({
	RateLocal = "Rate",
	GlobalLocal = "Rate",
	BytesLocal = "Rate",
	HeapLocal = "Rate",
	StartupOverflow = "Startup",
	PreHandshake = "Startup",
	Rejected = "Startup",
	Invalid = "Invalid",
	InstanceMissing = "InstanceMissing",
	InstanceGone = "InstanceGone",
	RefMismatch = "RefMismatch",
	EnumSkew = "EnumSkew",
	LatestOlder = "Late",
	Resimulating = "Invalid",
	Rehandshake = "Late",
	Rate = "Rate",
	Value = "Invalid",
	InstancePolicy = "Invalid",
	Guard = "Guard",
	UseVeto = "Guard",
	Suspended = "Suspended",
	PreListener = "PreListener",
	Iter = "Iter",
	Held = "Held",
	HoldExpired = "HoldExpired",
	NotRequired = "HoldExpired",
	NotGranted = "NotGranted",
	LowShed = "Shed",
	DgramShed = "Shed",
	BcastShed = "Shed",
	BacklogDesync = "Shed",
	Quarantined = "Rate",
	Backpressure = "Shed",
	Stale = "Shed",
	TicketInvalid = "Ticket",
	TicketReused = "Ticket",
	TicketExpired = "Ticket",
})
Const.DroppedFields = table.freeze({
	"Rate",
	"Invalid",
	"Guard",
	"Shed",
	"Late",
	"InstanceMissing",
	"InstanceGone",
	"RefMismatch",
	"EnumSkew",
	"PreListener",
	"Iter",
	"Held",
	"HoldExpired",
	"NotGranted",
	"Suspended",
	"Startup",
	"Ticket",
})
Const.RpcFields = table.freeze({ "Ok", "Err", "Timeout", "Busy", "Rejected", "NoHandler", "Disconnected" })

-- Counters --------------------------------------------------------------------
-- Wire data never supplies counter names. Lane counters are stored flat and grouped by
-- lane in reports.
Const.SecurityCounters = table.freeze({
	"FramesIn",
	"GateDrops",
	"InboundDeferred",
	"InboundLost",
	"Replays",
	"MacFailures",
	"DecodeFailures", -- counts by Structural, Budget, Value, Race and Policy class
	"Quarantines",
	"X25519Ops",
	"HelloShed",
	"HelloCooldown",
	"HelloTimeouts", -- sessions with no accepted Hello at HelloTimeout
	"HelloLate", -- those of them that became ready afterwards
	"ConfirmTimeouts", -- sessions whose Welcome was not confirmed at ConfirmTimeout
	"WelcomeResent",
	"StartupOverflow",
	"HoldOverflow",
	"HoldExpired",
	"PreReadyDrops",
	"StaleEpoch",
	"RehandshakeDropped",
	"RpcBusy",
	"RpcTimeouts",
	"RpcRejected",
	"LowShed",
	"DgramShed",
	"BcastShed",
	"FragAbandoned",
	"MemoryCeilingHits",
	-- The client fails a self-test or lacks required Blake3 support.
	"CryptoSelfTestFailed",
	"MacKernelSwitch", -- client MAC switch after an S2C canary or WELCOME recheck
	"DecoyKeys",
	"Decoys",
	"Tickets",
	"Signals",
	"Shield",
	"Resync", -- RESYNC sent by the client and honoured or throttled by the server
})
Const.TicketOutcomes = table.freeze({ "Issued", "Redeemed", "Invalid", "Reused", "Expired", "Evicted" })
Const.SignalKinds = table.freeze({ "RateBypass", "SeqGap", "HandlerCpu" })
Const.ShieldCounters = table.freeze({ "Engaged", "Deferred", "Shed" })
Const.ResyncCounters = table.freeze({ "Sent", "Honoured", "Throttled" })
-- Net.Stats().Phase counts client flush outcomes in Sched/Tab slots. Wait through Stale
-- correspond to Due codes in Sched/Phase.
Const.PhaseCounts = table.freeze({
	"Idle",
	"Wait",
	"Flush",
	"Sparse",
	"Probe",
	"Second",
	"Late",
	"Stale",
	"Slow",
	"Asks",
	"Answers",
	"Misses",
})

Const.OwnerAttribute = table.freeze({ Server = "SignetOwnerServer", Client = "SignetOwnerClient" })
-- The 32-byte server public key is published as hex so clients can start key exchange
-- early.
Const.ServerKeyAttribute = "SignetServerKey"
-- The Off attribute lets clients defer loading crypto. WELCOME decides the mode.
Const.ServerModeAttribute = "SignetServerMode"

Const.Prefix = "Signet: "

return table.freeze(Const)
