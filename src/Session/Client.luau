--!optimize 2
--!strict
-- The client verifies Welcome before adopting the server's profile. Ready fires after
-- dispatch of the frame containing REKEY, so startup values and events arrive first.

local Shapes = require(script.Parent.Parent.Core.Shapes)
local Lazy = require(script.Parent.Parent.Core.Lazy)
local Const = require(script.Parent.Parent.Core.Const)
local Defaults = require(script.Parent.Parent.Core.Defaults)
local CryptoLink = require(script.Parent.Parent.Core.CryptoLink)
local Nonce = require(script.Parent.Parent.Core.Nonce)
local Native = require(script.Parent.Parent.Core.Native)
local Kept = require(script.Parent.Parent.Core.Kept)
local Plain = require(script.Parent.Parent.Wire.Plain)
local Reader = require(script.Parent.Parent.Codec.Reader)
local Handshake = require(script.Parent.Parent.Wire.Handshake)
local Ids = require(script.Parent.Parent.Wire.Ids)
local Registry = require(script.Parent.Parent.Schema.Registry)
local Node = require(script.Parent.Parent.Schema.Node)
local Stats = require(script.Parent.Parent.Features.Stats)
local Values = require(script.Parent.Parent.Features.Values)
local Bucket = require(script.Parent.Parent.Gate.Bucket)
local Armed = require(script.Parent.Parent.Sched.Armed)
local LatestRx = require(script.Parent.Parent.Sched.LatestRx)
local Tab = require(script.Parent.Parent.Sched.Tab)
local GroupKey = require(script.Parent.GroupKey)

local Frame = CryptoLink.Frame
-- Even an Off Hello can get a signed Welcome. Load the signed exchange when the client
-- needs it.
local Exchange: typeof(require(script.Parent.Parent.Security.ClientExchange)) = nil :: any
local link: () -> () = nil :: any

type Runtime = Shapes.Runtime
type ClientSession = Shapes.ClientSession

type Waiter = { Thread: thread, Timer: any, Done: boolean }
-- Each receive state has its own failure count. A successful open advances Last and
-- resets the count.
type Streak = { Rx: Shapes.RxState?, Last: number, Count: number }

type Private = {
	Disconnects: { () -> () },
	Hello: buffer?, -- same bytes on every retry
	KeygenSeconds: number, -- CPU seconds to decide whether to run synchronously
	SeriesStart: number,
	ServerRandom: boolean,
	Decided: boolean, -- one Auto choice per client session across rekeys
	Begun: boolean,
	Pending: Handshake.WelcomeHeader?,
	OldRxU: Shapes.RxState?, -- previous session's receive sequence for unsigned U
	OldTxU: Shapes.TxState?, -- previous send sequence for Plain.GoOn in Off mode
	EarlyR: buffer?, -- last R frame received during key derivation
	PreJob: Shapes.X25519Job?, -- runs while Hello is in flight
	-- PreJob applies only if Welcome carries this public key.
	PrePub: buffer?,
	ExtraFlags: number, -- self-test flags found after startup
	MacRetried: boolean, -- one MAC retry per key series
	MacSwitched: boolean,
	CanaryAt: number,
	KManifest: buffer?,
	ReadyPending: boolean, -- fires after dispatch of the REKEY frame
	Readies: number,
	Waiters: { Waiter },
	Reader: Shapes.Reader?,
	Ctx: any,
	ProfileRef: Shapes.Profile?,
	FrameProfile: Shapes.FrameProfile?, -- shared by unicast and broadcast lanes
	GenericLeft: number,
	DeafR: Streak,
	DeafB: Streak,
	-- Exchange.NoKey tracks how long the client has lacked a broadcast key.
	LostKey: { Epoch: number, Rx: Shapes.RxState?, Last: number, Since: number },
	BKeyRx: Shapes.RxState?, -- receive state from the last REKEY
	BKeyLast: number, -- upper sequence limit for drain copies
	ResyncAt: number, -- last RESYNC sent or REHELLO received
	-- RESYNC must wait for the frame to finish and the cooldown to expire.
	WantKeyframes: boolean,
}

local Caps = Defaults.Caps
local LANE = Const.LaneId
local UNSIGNED_GAP = Const.Wire.UnsignedGap
local WINDOW = Const.Wire.ReplayWindow
local MODE_OFF = Const.Mode.Off
local FRAME = Const.Frame
local SINGLE_RECORD = Const.Wire.SingleRecord
local RPC_RES = Const.Ctrl.RpcRes
local RESYNC_COOLDOWN = Caps.ResyncClientCooldown
local STATUS = Const.Status
local MIRROR = Caps.BucketRefillClientMirror
local DT, CREDIT, COUNTS = Tab.Slots.DT, Tab.Slots.CREDIT, Tab.Slots.COUNTS
local ANSWERS = COUNTS - 1 + table.find(Const.PhaseCounts, "Answers") :: number
local MISSES = COUNTS - 1 + table.find(Const.PhaseCounts, "Misses") :: number
local WATCHDOG_EVERY = 32
local REKEY_CHECK = 2 -- seconds
local DECODE_SAMPLE_EVERY = 16 -- frames per DecodeMs percentile sample
-- Bit 1 of CONFIRM reports a MAC kernel switch. Reason 4 in REHELLO or Reject reports
-- crypto failure.
local REHELLO_CRYPTO = Const.Rehello.Crypto
local REJECT_CRYPTO = Const.RejectReason.Crypto
local CONFIRM_MAC_SWITCHED = Const.ConfirmFlags.MacSwitched
local EMPTY_FRAME = buffer.create(0)
local readu8 = buffer.readu8
local EMPTY_REFS: { any } = table.freeze({} :: { any })
-- No define has a negative name tag, so a revoked manifest slot can never match again.
local TOMB: any = table.freeze({ NameTag = -1 })
local REJECT_NAMES: { [number]: string } = {
	[Const.RejectReason.Version] = "Version",
	[Const.RejectReason.Closing] = "Closing",
	[REJECT_CRYPTO] = "Crypto",
}
local GATE_DROPS: { [string]: string } = { R = "GateDrops.R", B = "GateDrops.B", U = "GateDrops.U", V = "GateDrops.V" }
local MAC_FAILURES: { [string]: string } =
	{ R = "MacFailures.R", B = "MacFailures.B", U = "MacFailures.U", V = "MacFailures.V" }
local DECODE_FAILURES: { [string]: string } = {
	Structural = "DecodeFailures.Structural",
	Budget = "DecodeFailures.Budget",
	Value = "DecodeFailures.Value",
	Race = "DecodeFailures.Race",
	Policy = "DecodeFailures.Policy",
	Encode = "DecodeFailures.Structural",
	Ok = "DecodeFailures.Structural",
}

local GENERIC_CEILING_DEFAULT = math.max(Const.Wire.GenericCeilingMin, 16 * Const.Wire.MaxRelFrame)
local loaded, load = Lazy.Loaded, Lazy.Load
local function sibling(name: Lazy.Name): any
	return loaded[name] or load(name)
end

local Client = {}

-- A cold cache makes repeated lookups expensive. After accepting a frame, open saves
-- one array per lane in rt._Ways for receive. The first seven slots hold _FastEpoch,
-- records by wire id, the lane's ids and receive state, the profile for sequenced or
-- tagged frames, the epoch from the first byte and the order for unsequenced frames.
local STAMP, KNOWN, IDS, RX, FRAMING, GROUP, ORDER, HEARD, SECURITY, READER, STAGE, KIND, NAME, USE =
	1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14
local WAY: { [string]: number } = { R = 1, U = 2, B = 3, V = 4 }
-- The watchdog and DecodeMs counters span all lanes.
local WATCH, SAMPLE = 5, 6

local function newWays(rt: Runtime)
	(rt :: any)._Ways = { false, false, false, false, 1, 1 } :: { any }
end

-- Changes that leave _FastEpoch alone must clear the cached lanes explicitly.
local function forget(rt: Runtime)
	local ways = (rt :: any)._Ways
	ways[1], ways[2], ways[3], ways[4] = false, false, false, false
end

local function open(
	rt: Runtime,
	cs: ClientSession,
	p: Private,
	name: Shapes.Lane,
	rx: Shapes.RxState,
	ids: Shapes.SaltTables,
	fp: Shapes.FrameProfile,
	epoch: number?
)
	local ways, at = (rt :: any)._Ways, WAY[name]
	local stamp = (rt :: any)._FastEpoch
	if (ways[at] and ways[at][STAMP] == stamp) or cs.State ~= "Ready" or rt.State == "Stopped" or p.WantKeyframes then
		return
	end
	local state = rt.Sched and rt.Sched.Dispatch
	if state == nil then
		return
	end
	local plain, broadcast = fp.Mode == MODE_OFF, name == "B" or name == "V"
	local tap: any = rt.Debug
	-- The last seven slots hold lane and security counts, the reader, dispatch state,
	-- event kind, lane name and Use when listeners can run here.
	ways[at] = {
		stamp,
		{},
		ids,
		rx,
		if plain and (name == "R" or name == "B") then false else fp,
		if broadcast and rt.Profile.Mode ~= MODE_OFF then epoch else false,
		if broadcast then math.huge else 0,
		rt.Stats.Lanes[name],
		rt.Stats.Security,
		p.Reader,
		state,
		sibling("Dispatch").EventKind[name],
		name,
		not rt.Studio and (tap == nil or tap.Tap == nil) and rt.Use,
	}
end

local function session(rt: Runtime): ClientSession
	return rt.Client :: ClientSession
end

local function private(cs: ClientSession): Private
	return (cs :: any)._P :: Private
end

local function count(rt: Runtime, key: string, n: number?)
	local security = rt.Stats.Security
	security[key] = (security[key] or 0) + (n or 1)
end

local function lane(rt: Runtime, name: Shapes.Lane, bytes: number, out: boolean)
	local stats = rt.Stats.Lanes[name]
	if stats ~= nil then
		if out then
			stats.FramesOut += 1
			stats.BytesOut += bytes
		else
			stats.FramesIn += 1
			stats.BytesIn += bytes
		end
	end
end

local function backoff(rt: Runtime, attempt: number): number
	local base = math.min(Caps.HelloBackoffMax, Caps.HelloBackoffBase * Caps.HelloBackoffFactor ^ (attempt - 1))
	local u = Nonce.U32(rt) / 4294967296
	local jitter = Caps.HelloBackoffJitter
	return base * (1 - jitter + 2 * jitter * u)
end

local function resumeWaiters(rt: Runtime, ok: boolean, failure: string?)
	local p = private(session(rt))
	local list = p.Waiters
	if #list == 0 then
		return
	end
	p.Waiters = {}
	local scheduler = rt.Scheduler
	for _, waiter in list do
		if not waiter.Done then
			waiter.Done = true
			if waiter.Timer ~= nil then
				scheduler.Cancel(waiter.Timer)
			end
			-- A waiter can be cancelled while suspended.
			if coroutine.status(waiter.Thread) == "suspended" then
				scheduler.Spawn(waiter.Thread, ok, failure)
			end
		end
	end
end

local function sendHello(rt: Runtime)
	local cs = session(rt)
	local p = private(cs)
	local crypto: any = rt.Crypto
	local hello: buffer
	local existing = p.Hello
	if existing ~= nil then
		hello = existing
	else
		-- Even an Off Hello advertises the host's Blake3 support so a signing server
		-- can negotiate it.
		local blake3 = if crypto ~= nil then crypto.Blake3 else rt.Host.Blake3
		local caps = if blake3 ~= nil then Const.HelloCaps.Blake3 else 0
		local flags = if crypto ~= nil then Exchange.Flags(rt, p) else p.ExtraFlags
		hello = Handshake.WriteHello(cs.Pub, cs.Nonce :: buffer, flags, caps)
		p.Hello = hello
	end
	if pcall(rt.Transport.FireServer, "H", hello) then
		lane(rt, "H", buffer.len(hello), true)
	end
	cs.State = "Hello"
	cs.Attempt += 1
	cs.NextHelloAt = rt.Clock.Now() + backoff(rt, cs.Attempt)
	if crypto ~= nil then
		Exchange.PreExchange(rt, cs, p)
	end
end

-- The server cannot open pending records from a dead session. Count the drops by
-- member.
local function dropPending(rt: Runtime, s: Shapes.Stream)
	local Stream = sibling("Stream")
	local packMs = s._PackMs
	if packMs ~= nil then
		for _ = 1, s.Count do
			Stats.Drop(rt, packMs, Const.Drop.Rehandshake)
		end
		Stream.Clear(s)
		return
	end
	for k = s.Head, s.Count do
		local member = s.Member[k]
		if member ~= nil then
			Stats.Drop(rt, member, Const.Drop.Rehandshake)
		end
	end
	Stream.Clear(s)
end

-- New keys restart frame numbering at 1, so discard the previous PHASE records.
local function dropPhase(rt: Runtime, cs: ClientSession)
	local T = rt.Tab :: Shapes.Tab
	T[DT] = false
	cs.Phase = nil
end

local function newKeySeries(rt: Runtime)
	local cs = session(rt)
	local p = private(cs)
	forget(rt)
	local now = rt.Clock.Now()
	if cs.Keys ~= nil then
		Tab.Close(rt)
		dropPending(rt, cs.Ctrl)
		dropPending(rt, cs.Rel)
		dropPending(rt, cs.Dgram)
		sibling("Datagram").Clear(rt, cs.Latest)
		cs.Keys = nil
		cs.TxR = nil
		cs.Unsent = nil
		dropPhase(rt, cs)
		p.OldRxU = cs.RxU
		p.OldTxU = if rt.Profile.Mode == Const.Mode.Off then cs.TxU else nil
		cs.TxU = nil
		cs.RxR = nil
		cs.RxU = nil
		cs.IdsC2S = nil
		cs.IdsS2C = nil
		cs.State = "Init"
		Armed.Bump(rt)
		-- Calls sent under the previous keys cannot get replies. Calls still waiting
		-- for the handshake survive.
		sibling("Rpc").Rekeyed(rt, nil)
	else
		cs.State = "Init"
		Armed.Bump(rt)
	end
	GroupKey.Reset(rt)
	p.WantKeyframes = false -- the next drain supplies keyframes
	p.ReadyPending = false
	p.EarlyR = nil
	p.Pending = nil
	p.PreJob = nil
	p.PrePub = nil
	p.Hello = nil
	p.MacRetried = false
	p.MacSwitched = false
	cs.ExchangeJob = nil
	cs.Attempt = 0
	cs.WelcomeFailures = 0
	cs.NextHelloAt = math.huge
	p.SeriesStart = now
	if rt.Crypto == nil then
		-- An Off Hello carries a zero key, so a signed Welcome needs a fresh key
		-- series.
		cs.Nonce = Nonce.Bytes(rt, 8)
		cs.Secret = nil
		cs.Pub = nil
		cs.KeygenJob = nil
		sendHello(rt)
		return
	end
	Exchange.KeySeries(rt, cs, p)
end

local function welcomeFailed(rt: Runtime, restart: boolean?)
	local cs = session(rt)
	if restart then
		newKeySeries(rt)
		return
	end
	cs.WelcomeFailures += 1
	cs.ExchangeJob = nil
	private(cs).EarlyR = nil
	private(cs).Pending = nil
	if cs.WelcomeFailures >= Caps.WelcomeFailuresPerKey then
		-- A retry gets the same unreadable Welcome. Spend a rekey attempt after
		-- repeated failures.
		newKeySeries(rt)
	else
		cs.State = "Hello" -- retry with the server's cached Welcome
	end
end

-- A verified Welcome can select unsigned server traffic. The client still sends in the
-- negotiated session mode.
local function frameProfile(rt: Runtime, p: Private): Shapes.FrameProfile
	local profile = rt.Profile
	local cached = p.FrameProfile
	if p.ProfileRef ~= profile or cached == nil then
		p.ProfileRef = profile
		local plain = profile.PlainS2C
		cached = {
			Mode = if plain then MODE_OFF else profile.Mode,
			TagBytes = profile.TagBytes,
			Blake3 = if plain then false else profile.Blake3,
		}
		p.FrameProfile = cached
	end
	return cached :: Shapes.FrameProfile
end

-- Welcome ---------------------------------------------------------------------

-- Keep malformed bodies and manifest failures inside the protected call.
local function install(rt: Runtime, header: Handshake.WelcomeHeader, shared: buffer?): (boolean, boolean?)
	if shared == nil then
		return false, nil
	end
	local cs = session(rt)
	local p = private(cs)
	local kernels = rt.Crypto
	local profile = table.clone(header.Profile)
	if profile.Blake3 and (kernels == nil or kernels.Blake3 == nil) then
		-- The server can only select capabilities advertised in Hello.
		return false, nil
	end
	local off = profile.Mode == MODE_OFF
	local keys: Shapes.SessionKeys, body: any, kManifest: buffer
	if kernels ~= nil then
		local restart: boolean
		keys, body, kManifest, restart = Exchange.Open(rt, cs, p, header, shared)
		if restart then
			return false, true
		end
	elseif off then
		keys, kManifest = Plain.SessionKeys(), buffer.create(32)
		local bodyBytes = Handshake.OpenWelcomeBody(nil, header, nil)
		body = if bodyBytes ~= nil then Handshake.ReadWelcomeBody(bodyBytes) else nil
	end
	if body == nil then
		return false, nil
	end
	local now = rt.Clock.Now()
	rt.Profile = profile
	local limits = body.Limits
	cs.Limits = limits
	p.GenericLeft = math.max(Const.Wire.GenericCeilingMin, 16 * limits.MaxRelFrame)
	-- Client mirrors allow for clock skew. The reliable frame bucket refills at RelFps
	-- itself. Both peers keep theirs across rekeys.
	local old = cs.Mirror
	local frames: Shapes.Bucket
	if old ~= nil and old.RFrames ~= nil then
		frames = old.RFrames
		Bucket.SetRate(frames, limits.RelFps, limits.RelFpsBurst * MIRROR, now)
	else
		frames = Bucket.New(limits.RelFps, limits.RelFpsBurst * MIRROR, now)
	end
	cs.Mirror = {
		RBytes = Bucket.New(limits.RelBps, limits.RelBpsBurst * MIRROR, now, MIRROR),
		UBytes = Bucket.New(limits.UnrelBps, limits.UnrelBpsBurst * MIRROR, now, MIRROR),
		Heap = Bucket.New(limits.HeapPerSecond, limits.HeapBurst * MIRROR, now, MIRROR),
		Events = Bucket.New(limits.EventsPerSecond, limits.EventsBurst, now, MIRROR),
		RFrames = frames,
	}
	-- Fragments on R and B cannot complete across a change of keys or epoch.
	sibling("Records").DropReassembly(rt, cs)
	cs.Keys = keys
	cs.TxR = Frame.NewTx(keys.C2S_R, LANE.R)
	dropPhase(rt, cs)
	local txU = Frame.NewTx(keys.C2S_U, LANE.U)
	if off then
		-- The server accepts the first unsigned sequence as it arrives.
		Plain.GoOn(txU, p.OldTxU, UNSIGNED_GAP)
	end
	cs.TxU, p.OldTxU = txU, nil
	cs.RxR = Frame.NewRx(keys.S2C_R, LANE.R, WINDOW, true)
	local oldRxU, rxU = p.OldRxU, Frame.NewRx(keys.S2C_U, LANE.U, WINDOW)
	-- Start beyond the last unsigned sequence received but within the gap the server
	-- leaves. If no frame arrived, the server may be several gaps ahead. Accept its
	-- first sequence in that case.
	if oldRxU ~= nil and (off or profile.PlainS2C) and oldRxU.Highest ~= (oldRxU.From or 0) then
		rxU.Highest = oldRxU.Highest + UNSIGNED_GAP
		rxU.From = rxU.Highest
	end
	cs.RxU, p.OldRxU = rxU, nil
	-- Security/Frame keeps the real client send keys. Exchange.Hide leaves decoys in
	-- the exposed states.
	if kernels ~= nil then
		Exchange.Hide(rt, cs, keys)
	end
	keys.Master = nil
	-- The new unreliable sequence makes previous Latest comparisons invalid.
	sibling("Datagram").ResetLatestRx(rt, "U")
	local salt = profile.SaltIds and not off
	cs.IdsC2S = Ids.New(if salt then keys.IdsC2S else nil)
	cs.IdsS2C = Ids.New(if salt then keys.IdsS2C else nil)
	p.KManifest = kManifest
	for _, ds in rt.DefineList do
		ds.Slot = nil
		ds.Acked = false
		ds.Mismatch = false
		ds.Live = false
	end
	Registry.MatchManifest(rt, body.Entries, kManifest, 1)
	GroupKey.Reset(rt)
	-- The first R frame starts with CONFIRM. Queue DEFINE_ACK next, before Sched/Flush
	-- and Sched/Hold release the startup records.
	local Stream = sibling("Stream")
	Stream.Clear(cs.Ctrl)
	local nonce8 = buffer.create(Const.ConfirmNonceBytes)
	buffer.copy(nonce8, 0, header.ServerNonce, 0, Const.ConfirmNonceBytes)
	local Records = sibling("Records")
	Records.WriteConfirm(cs.Ctrl, nonce8, if p.MacSwitched then CONFIRM_MAC_SWITCHED else 0)
	local acks: { { Slot: number, Status: number } } = {}
	-- The registry matches local defines in manifest slot order.
	for slot, entry in cs.Manifest do
		local ds = entry.Define
		if ds ~= nil then
			local granted: any = ds
			granted._Revoked = nil
			-- An acknowledgement can reach the server after REKEY. As with a late
			-- define, wait for LIVE before accepting broadcasts.
			ds.Acked = true
			table.insert(acks, { Slot = slot, Status = if ds.Fits then 0 else 1 })
		end
	end
	-- Control records cannot fragment. Allow up to 4 bytes per acknowledgement and 16
	-- bytes of overhead so each batch fits one frame.
	local most = math.max((math.min(limits.MaxRelFrame, limits.RelBpsBurst * MIRROR) - 16) // 4, 1)
	for i = 1, #acks, most do
		local part = if #acks <= most then acks else table.move(acks, i, math.min(i + most - 1, #acks), 1, {})
		Records.WriteDefineAck(cs.Ctrl, part)
	end
	sibling("Hold").ClientRekeyed(rt)
	cs.State = "Keyed"
	-- REHELLO starts a fresh key series, so no later Welcome needs this secret.
	cs.Secret = nil
	cs.HandshakeSeconds = now - p.SeriesStart
	cs.WelcomeFailures = 0
	cs.NextHelloAt = math.huge
	cs.ExchangeJob = nil
	p.Pending = nil
	p.PreJob, p.PrePub = nil, nil
	cs.WantFlush = true
	-- Bank one flush period so CONFIRM can leave on the first Heartbeat after Welcome,
	-- even during loading.
	local T = rt.Tab :: Shapes.Tab
	T[CREDIT] = math.max(T[CREDIT], 1 / (if limits.FlushHz > 0 then limits.FlushHz else Caps.ClientFlushHz))
	sibling("Flush").MarkDirty(rt)
	return true, nil
end

-- The server can request a handshake or announce quarantine while the client derives
-- keys. Read the saved R frame once the keys are ready or both peers could wait for
-- each other.
local function finishWelcome(rt: Runtime, header: Handshake.WelcomeHeader, shared: buffer?)
	local p = private(session(rt))
	local early = p.EarlyR
	p.EarlyR = nil
	local ok, installed, restart = pcall(install, rt, header, shared)
	if not ok or installed ~= true then
		welcomeFailed(rt, ok and restart == true)
	elseif early ~= nil then
		Client.OnR(rt, early)
	end
end

local function dropQueued(rt: Runtime, s: Shapes.Stream)
	local Stream = sibling("Stream")
	for k = s.Head, s.Count do
		local member = s.Member[k]
		if member ~= nil then
			Stats.Drop(rt, member, Const.Drop.Rejected)
		end
	end
	Stream.Clear(s)
end

local function stop(rt: Runtime, cs: ClientSession, name: string)
	cs.State = "Rejected"
	forget(rt)
	cs.Rejected = name
	cs.NextHelloAt = math.huge
	cs.KeygenJob = nil
	cs.ExchangeJob = nil
	local p = private(cs)
	p.PreJob, p.PrePub, p.EarlyR = nil, nil, nil
	dropQueued(rt, cs.Startup)
	dropQueued(rt, cs.Hold)
	sibling("Rpc").Rekeyed(rt, nil)
	rt.Signals.Rejected:Fire(name)
	resumeWaiters(rt, false, name)
end

local function onReject(rt: Runtime, f: buffer)
	local cs = session(rt)
	local state = cs.State
	if state ~= "Hello" and state ~= "Deriving" then
		return -- no Hello awaiting a reply
	end
	local ok, reason = pcall(Handshake.ReadReject, f)
	local name = if ok and reason ~= nil then REJECT_NAMES[reason] else nil
	if name ~= nil then
		stop(rt, cs, name :: string)
	end
end

local function onWelcome(rt: Runtime, f: buffer)
	local cs = session(rt)
	local p = private(cs)
	if cs.State ~= "Hello" then
		return -- duplicate or late Welcome
	end
	local okHeader, header = pcall(Handshake.ReadWelcome, f)
	if not okHeader or header == nil then
		welcomeFailed(rt)
		return
	end
	if header.Profile.Mode == MODE_OFF then
		cs.State = "Deriving"
		finishWelcome(rt, header, buffer.create(32))
	elseif rt.Crypto ~= nil then
		Exchange.Welcome(rt, cs, p, header)
	elseif CryptoLink.Present() then
		-- An Off Hello carries no key, so a signed Welcome needs a fresh exchange.
		CryptoLink.Ensure(rt)
		link()
		Exchange.Choose(rt, p)
		newKeySeries(rt)
	else
		-- Without Security the client cannot honour a signed Welcome. Reject it
		-- permanently to prevent an unsigned fallback.
		stop(rt, cs, "Crypto")
		error(CryptoLink.Missing(rt), 0)
	end
end

-- Client startup --------------------------------------------------------------
function Client.Init(rt: Runtime): ()
	local Stream = sibling("Stream")
	local cs: ClientSession = {
		State = "Init",
		Attempt = 0,
		NextHelloAt = math.huge,
		Secret = nil,
		Pub = nil,
		Nonce = nil,
		KeygenJob = nil,
		ExchangeJob = nil,
		WelcomeFailures = 0,
		Keys = nil,
		TxR = nil,
		TxU = nil,
		RxR = nil,
		RxU = nil,
		IdsC2S = nil,
		IdsS2C = nil,
		Manifest = {},
		Limits = nil,
		Ctrl = Stream.New(),
		Rel = Stream.New(),
		Dgram = Stream.New(0),
		Latest = {},
		Startup = Stream.New(0),
		Hold = Stream.New(0),
		Phase = nil,
		WantFlush = false,
		Unsent = nil,
		RpcOut = {},
		NextCorr = 0,
		Reasm = nil,
		Rejected = nil,
		HandshakeSeconds = 0,
		Rekeyed = false,
		Mirror = nil,
	}
	local p: Private = {
		Disconnects = {},
		Hello = nil,
		KeygenSeconds = 0,
		SeriesStart = 0,
		ServerRandom = false,
		Decided = false,
		Begun = false,
		Pending = nil,
		PreJob = nil,
		PrePub = nil,
		ExtraFlags = 0,
		MacRetried = false,
		MacSwitched = false,
		CanaryAt = -math.huge,
		KManifest = nil,
		ReadyPending = false,
		Readies = 0,
		Waiters = {},
		Reader = nil,
		Ctx = nil,
		ProfileRef = nil,
		FrameProfile = nil,
		GenericLeft = GENERIC_CEILING_DEFAULT,
		DeafR = { Rx = nil, Last = 0, Count = 0 },
		DeafB = { Rx = nil, Last = 0, Count = 0 },
		LostKey = { Epoch = 0, Rx = nil, Last = 0, Since = 0 },
		BKeyRx = nil,
		BKeyLast = 0,
		ResyncAt = -math.huge,
		WantKeyframes = false,
	}
	local raw: any = cs
	raw._P = p
	rt.Client = cs
	newWays(rt)
	Armed.Bump(rt)
	if rt.Crypto ~= nil then
		-- Runtime creates the crypto state before Client.Init links the exchange.
		link()
	end
end

function Client.Start(rt: Runtime): ()
	local cs = session(rt)
	local p = private(cs)
	local transport = rt.Transport
	-- Start connects every lane before sending Hello. If Hello went out early, the
	-- engine queues Welcome until the handshake listener connects.
	local d = p.Disconnects
	local function connect(name: Shapes.Lane, handler: (...any) -> ())
		table.insert(d, transport.Connect(name, if rt.Studio then Stats.Labelled("Signet:recv", handler) else handler))
	end
	connect("H", function(...: any)
		Client.OnH(rt, ...)
	end)
	table.insert(d, transport.Connect("R", Kept.Handler(Client, "OnR", rt, rt.Studio)))
	table.insert(d, transport.Connect("B", Kept.Handler(Client, "OnB", rt, rt.Studio)))
	table.insert(d, transport.Connect("U", Kept.Handler(Client, "OnU", rt, rt.Studio)))
	table.insert(d, transport.Connect("V", Kept.Handler(Client, "OnV", rt, rt.Studio)))
	Client.Begin(rt)
end

function Client.EarlyHello(rt: Runtime, kind: ("Lazy" | "Bor")?): boolean
	if rt.Config.Client.KeyExchange == "ServerRandom" then
		return true
	end
	link()
	return Exchange.EarlyHello(rt, kind)
end

-- An early Hello lets engine loading overlap the round trip. Begin the exchange only
-- once.
local function begin(rt: Runtime, p: Private)
	if rt.Crypto ~= nil then
		-- Init skips linking if the runtime has no crypto state yet.
		link()
		Exchange.Choose(rt, p)
	end
	newKeySeries(rt)
end

function Client.Begin(rt: Runtime): ()
	local cs = session(rt)
	local p = private(cs)
	if p.Begun then
		return
	end
	p.Begun = true
	local ok, problem = pcall(begin, rt, p)
	if not ok then
		p.Begun = false -- no Hello or keys yet, so Start can try again
		error(problem, 0)
	end
end

function Client.Stop(rt: Runtime): ()
	local cs = rt.Client
	if cs == nil then
		return
	end
	forget(rt)
	local p = private(cs)
	local list = p.Disconnects
	p.Disconnects = {}
	for _, disconnect in list do
		pcall(disconnect)
	end
	resumeWaiters(rt, false, "Timeout")
end

local function advance(rt: Runtime, cs: ClientSession, now: number, dt: number): boolean
	local state = cs.State
	if state == "Hello" then
		local p = private(cs)
		local pre = p.PreJob
		local stepped = pre ~= nil and not pre.Done
		if stepped then
			Exchange.Slice(rt, cs, p, state, dt)
		end
		if now >= cs.NextHelloAt then
			sendHello(rt)
		end
		return stepped
	elseif
		(state == "Init" and cs.KeygenJob ~= nil)
		or (state == "Deriving" and cs.ExchangeJob ~= nil and private(cs).Pending ~= nil)
	then
		Exchange.Slice(rt, cs, private(cs), state, dt)
		return true
	end
	return false
end

function Client.Step(rt: Runtime, dt: number): ()
	local cs = rt.Client
	if cs == nil then
		return
	end
	local now = rt.Clock.Now()
	sibling("Lifecycle").RefreshOwner(rt, now)
	advance(rt, cs, now, dt)
end

--- Advances key generation and retries Hello during Preload. The exchange with the
--- published key waits for Start so it does not compete with loading.
function Client.Prestep(rt: Runtime, dt: number?): boolean
	local cs = rt.Client
	if cs == nil then
		return false
	end
	local now = rt.Clock.Now()
	if cs.State == "Hello" then
		if now >= cs.NextHelloAt then
			sendHello(rt)
		end
		return false
	end
	return advance(rt, cs, now, dt or 0)
end

local function watchdog(rt: Runtime)
	-- Frame handling reads the Heartbeat's clocks.
	Tab.CatchUp(rt)
	local ways = (rt :: any)._Ways
	local more = ways[WATCH] - 1
	if more > 0 then
		ways[WATCH] = more
		return
	end
	ways[WATCH] = WATCHDOG_EVERY
	sibling("Lifecycle").Watchdog(rt)
end

-- Receiving frames ------------------------------------------------------------
function Client.OnH(rt: Runtime, ...: any): ()
	sibling("Lifecycle").Watchdog(rt)
	local f = ...
	if typeof(f) == "buffer" and buffer.len(f) >= 1 and rt.Client ~= nil then
		lane(rt, "H", buffer.len(f), false)
		local msg = buffer.readu8(f, 0)
		if msg == Const.Msg.Welcome then
			onWelcome(rt, f)
		elseif msg == Const.Msg.Reject then
			onReject(rt, f)
		end
	end
end

local function reader(rt: Runtime, p: Private): Shapes.Reader
	local r = p.Reader
	if r == nil then
		-- Live clients with the Lazy crypto kernel run interpreted Luau.
		r = Reader.New(Native.Interpreted(rt))
		r.Direction = "S2C"
		r.Sender = nil
		r.Host = rt.Host
		p.Reader = r
	end
	return r :: Shapes.Reader
end

local function becomeReady(rt: Runtime)
	local cs = session(rt)
	local p = private(cs)
	p.ReadyPending = false
	cs.State = "Ready"
	cs.Rekeyed = p.Readies > 0
	p.Readies += 1
	rt.Signals.Ready:Fire(table.freeze({ Rekeyed = cs.Rekeyed, HandshakeSeconds = cs.HandshakeSeconds }))
	resumeWaiters(rt, true, nil)
end

local function parse(
	rt: Runtime,
	cs: ClientSession,
	p: Private,
	laneName: Shapes.Lane,
	broadcast: boolean,
	ids: Shapes.SaltTables,
	f: buffer,
	off: number,
	len: number,
	refs: { any },
	refCount: number,
	seq: number,
	epoch: number?,
	single: boolean,
	staged: boolean? -- first events already read by receive
)
	local cpu = rt.Clock.Cpu
	local ways = (rt :: any)._Ways
	local more = ways[SAMPLE] - 1
	local sampled = more <= 0
	ways[SAMPLE] = if sampled then DECODE_SAMPLE_EVERY else more
	local started = if sampled then cpu() else 0
	local r = p.Reader or reader(rt, p)
	r.Buf = f
	r.Limit = off + len
	r.Refs = refs
	r.RefCount = refCount
	r.RefCursor = 0
	r.Skip = false
	r.HeapUsed = 0
	r.GenericLeft = p.GenericLeft
	-- A server timestamp needs only the Heartbeat's time to choose the right window of
	-- plus or minus 2.3 hours.
	r.ServerTime = rt.ServerTimeNow
	r.MaxRewind = rt.Config.Server.MaxRewind
	r.FailStatus = 0
	r.FailPath = nil
	r.TicketN = 0
	local ctx = p.Ctx
	if ctx == nil then
		ctx = {
			Runtime = rt,
			Direction = "S2C",
			Nested = { Frag = false },
			Player = nil,
			Server = false,
			Members = Registry.IdMap(rt, "S2C"),
			Preset = true,
		}
		p.Ctx = ctx
	end
	ctx.Session = cs
	ctx.Lane = laneName
	ctx.Broadcast = broadcast
	ctx.Reader = r
	ctx.Ids = ids
	ctx.Nested.Frag = false
	ctx.Events = 0
	ctx.Epoch = epoch
	ctx.Retired = laneName == "V" and epoch ~= (rt.GroupKey :: any).Current
	ctx.Seq = seq
	ctx.Single = single
	local Dispatch = sibling("Dispatch")
	local Records = sibling("Records")
	local mark = if staged then 0 else Dispatch.Mark(rt)
	local ok, status = pcall(Records.Parse, rt, ctx, off, off + len)
	-- A quiet client may receive nothing else this session. Release the frame and its
	-- references here.
	r.Buf, r.Limit = EMPTY_FRAME, 0
	r.Refs, r.RefCount, r.RefCursor = EMPTY_REFS, 0, 0
	-- A decoder can raise with Skip set. The next receive reuses this reader.
	r.Skip = false
	if not ok or type(status) ~= "number" then
		status = STATUS.Malformed
	end
	if sampled then
		Stats.Sample(rt, "DecodeMs", (cpu() - started) * 1000)
	end
	if status ~= STATUS.Ok then
		-- A bad server frame counts as a drop. The client neither issues a strike nor
		-- requests a resync.
		Dispatch.Rollback(rt, mark)
		count(rt, DECODE_FAILURES[Const.StatusClass(status)])
		return
	end
	Dispatch.Run(rt)
	-- Ready must follow all startup records in the REKEY frame that ends the drain.
	if p.ReadyPending and cs.State == "Keyed" then
		becomeReady(rt)
	end
end

-- Send RESYNC before discarding the current keys. The ordered transport delivers the
-- next Hello after it.
local function resync(rt: Runtime, cs: ClientSession, p: Private, laneId: number): boolean
	local now = rt.Clock.Now()
	local tx = cs.TxR
	local confirmSent = if rt.Profile.Mode == MODE_OFF
		then (cs.State == "Ready" or cs.Ctrl.Count < cs.Ctrl.Head)
		else (tx ~= nil and tx.Seq >= 1)
	if now - p.ResyncAt < RESYNC_COOLDOWN or tx == nil or not confirmSent or cs.Unsent ~= nil then
		-- CONFIRM must be sealed before RESYNC.
		return false
	end
	p.ResyncAt = now
	local s = sibling("Stream").New()
	sibling("Records").WriteResync(s, laneId)
	-- PlainS2C affects only receive framing.
	local profile = rt.Profile
	local txProfile = { Mode = profile.Mode, TagBytes = profile.TagBytes, Blake3 = profile.Blake3 }
	local frame = Frame.Seal(rt.Crypto, tx, txProfile, false, 0, 0, s.Buf, 0, s.N)
	if pcall(rt.Transport.FireServer, "R", frame) then
		lane(rt, "R", buffer.len(frame), true)
	end
	count(rt, "Resync.Sent")
	newKeySeries(rt)
	return true
end

-- Keep the request through cooldown so a failed delta can recover without another Set.
local function keyframes(rt: Runtime, cs: ClientSession, p: Private)
	if not resync(rt, cs, p, LANE.R) and p.ResyncAt > -math.huge then
		sibling("Wake").At(rt, p.ResyncAt + RESYNC_COOLDOWN)
	end
end

local function keyed(cs: ClientSession?): boolean
	return cs ~= nil and (cs.State == "Keyed" or cs.State == "Ready")
end

local function unicast(rt: Runtime, laneName: "R" | "U", ...: any)
	local f = ...
	if typeof(f) ~= "buffer" then
		return
	end
	local len = buffer.len(f)
	local lstats = rt.Stats.Lanes[laneName]
	if lstats ~= nil then
		lstats.FramesIn += 1
		lstats.BytesIn += len
	end
	local cs = rt.Client
	if not keyed(cs) then
		if cs ~= nil and cs.State == "Deriving" and laneName == "R" and select("#", ...) == 1 then
			private(cs).EarlyR = f
		end
		count(rt, "PreReadyDrops")
		return
	end
	local c = cs :: ClientSession
	local n = select("#", ...)
	if n - 1 > Const.Wire.RefsS2C then
		count(rt, GATE_DROPS[laneName])
		return
	end
	local refs = if n > 1 then { select(2, ...) } else EMPTY_REFS
	local dgram = laneName == "U"
	local rx = (if dgram then c.RxU else c.RxR) :: Shapes.RxState
	local p = private(c)
	local fp = p.FrameProfile :: Shapes.FrameProfile
	if fp == nil or p.ProfileRef ~= rt.Profile then
		fp = frameProfile(rt, p)
	end
	local status, seq = Frame.Check(rx, fp, dgram, 0, f)
	local opened, off, plen = status, 0, 0
	if status == FRAME.Ok then
		opened, off, plen = Frame.Open(rt.Crypto, rx, fp, dgram, 0, f, seq)
	end
	if opened ~= FRAME.Ok then
		-- Only signed frames can retry authentication or search later sequence windows.
		local x = Exchange
		if x ~= nil then
			opened, off, plen, seq = x.Reopen(rt, p, rx, fp, laneName, f, status, seq)
		end
		if opened ~= FRAME.Ok then
			if status == FRAME.Ok then
				count(rt, MAC_FAILURES[laneName])
			elseif status == FRAME.Replay then
				count(rt, "Replays")
			end
			count(rt, GATE_DROPS[laneName])
			if x ~= nil and not dgram and status ~= FRAME.Short then
				x.Unopened(rt, c, p, p.DeafR, LANE.R, rx)
			end
			return
		end
	end
	local sec = rt.Stats.Security
	sec.FramesIn = (sec.FramesIn or 0) + 1
	local ids = c.IdsS2C :: Shapes.SaltTables
	parse(rt, c, p, laneName, false, ids, f, off, plen, refs, n - 1, seq, nil, false)
	if p.WantKeyframes then
		keyframes(rt, c, p)
	end
	if c.IdsS2C == ids then
		open(rt, c, p, laneName, rx, ids, fp)
	end
end

--- Defers resync until parsing ends so the whole frame uses the same keys.
function Client.WantKeyframes(rt: Runtime): ()
	local cs = rt.Client
	if cs ~= nil then
		private(cs).WantKeyframes = true
		forget(rt)
	end
end

function Client.Keyframes(rt: Runtime): ()
	local cs = rt.Client
	if keyed(cs) then
		local c = cs :: ClientSession
		local p: Private? = private(c)
		if p ~= nil and p.WantKeyframes then
			keyframes(rt, c, p)
		end
	end
end

local function broadcast(rt: Runtime, laneName: "B" | "V", ...: any)
	local f = ...
	if typeof(f) ~= "buffer" then
		return
	end
	local len = buffer.len(f)
	local lstats = rt.Stats.Lanes[laneName]
	if lstats ~= nil then
		lstats.FramesIn += 1
		lstats.BytesIn += len
	end
	local cs = rt.Client
	local curEpoch: number? = (rt.GroupKey :: any).Current
	if not keyed(cs) or curEpoch == nil then
		count(rt, "PreReadyDrops") -- no group key until REKEY ends the drain
		return
	end
	local c = cs :: ClientSession
	local n = select("#", ...)
	if n - 1 > Const.Wire.RefsS2C then
		count(rt, GATE_DROPS[laneName])
		return
	end
	local p = private(c)
	local fp = p.FrameProfile :: Shapes.FrameProfile
	if fp == nil or p.ProfileRef ~= rt.Profile then
		fp = frameProfile(rt, p)
	end
	-- Unsigned B/V frames still carry an epoch in an Integrity session.
	local prefix = if rt.Profile.Mode == MODE_OFF then 0 else 1
	local epoch: number
	local single = false
	if prefix == 1 then
		if len < 1 then
			count(rt, GATE_DROPS[laneName])
			return
		end
		epoch = buffer.readu8(f, 0)
		if epoch >= SINGLE_RECORD and laneName == "B" then
			-- A single record omits lenRefs. On signed B the tag covers this header
			-- bit.
			single = true
			epoch -= SINGLE_RECORD
		end
	else
		epoch = curEpoch -- no epoch byte in Off mode
	end
	local rx, ids = GroupKey.ForReceive(rt, epoch, laneName)
	if rx == nil then
		count(rt, GATE_DROPS[laneName])
		if Exchange ~= nil and (rt.GroupKey :: any).Epochs[epoch] == nil then
			Exchange.NoKey(rt, c, p, epoch, (rt.GroupKey :: any).Epochs[curEpoch].RxV)
		end
		return
	end
	local dgram = laneName == "V"
	local status, seq = Frame.Check(rx, fp, dgram, prefix, f)
	local opened, off, plen = status, 0, 0
	if status == FRAME.Ok then
		opened, off, plen = Frame.Open(rt.Crypto, rx, fp, dgram, prefix, f, seq)
	end
	if opened ~= FRAME.Ok then
		-- As for unicast, skip the gap windows once for a joiner's drain copies.
		local x = Exchange
		if x ~= nil then
			opened, off, plen, seq = x.Reopen(rt, p, rx, fp, laneName, f, status, seq)
		end
		if opened ~= FRAME.Ok then
			-- Frames at or below bStart already arrived as drain copies. They can
			-- report Replay, or Mac if at least 128 behind.
			if status == FRAME.Ok then
				count(rt, MAC_FAILURES[laneName])
			end
			count(rt, GATE_DROPS[laneName])
			if x ~= nil and not dgram and status ~= FRAME.Short and (rx ~= p.BKeyRx or rx.Last ~= p.BKeyLast) then
				x.Unopened(rt, c, p, p.DeafB, LANE.B, rx)
			end
			return
		end
	end
	local sec = rt.Stats.Security
	sec.FramesIn = (sec.FramesIn or 0) + 1
	if fp.Mode == MODE_OFF and not dgram then
		-- Unsigned B frames in Off or PlainS2C have no sequence. Sched/Hold sends REKEY
		-- and LIVE after this Heartbeat's B frames. Ordered H/R/B delivery puts each B
		-- frame past every earlier boundary.
		seq = math.huge
	end
	local refs = if n > 1 then { select(2, ...) } else EMPTY_REFS
	parse(rt, c, p, laneName, true, ids :: Shapes.SaltTables, f, off, plen, refs, n - 1, seq, epoch, single)
	-- A listener can process another REKEY with the same epoch number. Cache the
	-- receive window only if the ids still match.
	if epoch == (rt.GroupKey :: any).Current and GroupKey.EpochIds(rt, epoch) == ids then
		open(rt, c, p, laneName, rx, ids :: Shapes.SaltTables, fp, epoch)
	end
end

-- Record decoding and dispatch ------------------------------------------------
-- On R, id 0 can mean a call reply or another control record. Try answer first and
-- leave other controls to the parser.
local ANSWER = table.freeze({})
local settle: (rt: Runtime, pending: any, status: number, value: any, detail: string?) -> () = nil :: any
local replyKind = 0

-- Read the correlation id at offset `at` and stage the reply after the first i values,
-- as Rpc.OnResponse does. Return the end offset, or nil to let the parser handle a late
-- or failed reply, an Instance or an undecodable value.
local function answer(
	rt: Runtime,
	way: { any },
	f: buffer,
	at: number,
	ending: number,
	staged: { any },
	i: number
): number?
	if at + 2 > ending or readu8(f, at - 1) ~= RPC_RES then
		return nil
	end
	local out, corr = (rt.Client :: ClientSession).RpcOut, readu8(f, at)
	local pending: any = if out ~= nil and corr < 0x80 then out[corr] else nil
	local size, body = readu8(f, at + 1), at + 2
	if size >= 0x80 then
		local high = if body < ending then readu8(f, body) else 0x80
		if high >= 0x80 then
			return nil
		end
		size += (high - 1) * 128
		body += 1
	end
	local last = body + size // 2
	if size % 2 == 1 or pending == nil or pending._Replied then
		return nil
	end
	local ms, known = pending.Member, way[KNOWN]
	local entry = known[ms]
	if entry == nil then
		local codec, D = ms.Record.Response.S2C, sibling("Dispatch")
		entry = Node.Own(codec) and { codec.Decode, not D.Leaf[codec._EncodeMode] }
		known[ms] = entry
		settle, replyKind = sibling("Rpc").Settle, D.ReplyKind
	end
	if not entry then
		return nil
	end
	local r, decode = way[READER], entry[1]
	local ok, status, c = true, 0, 0
	if entry[2] then
		ok, status, c = pcall(decode, r, body, staged, i + 9)
	else
		status, c = decode(r, body, staged, i + 9)
	end
	if not ok or status ~= 0 or c ~= last then
		staged[i + 9] = nil
		return nil
	end
	ms.Stats.BytesIn += last - body
	pending._Replied = true
	staged[i + 1], staged[i + 2], staged[i + 3] = replyKind, ms, nil
	staged[i + 4], staged[i + 5], staged[i + 6] = 0, 4, nil
	staged[i + 7], staged[i + 8], staged[i + 10] = pending, 0, nil
	return last
end

-- Each cached entry holds the decoder, arity, member, protection flag, LatestKey and
-- sequence after which the define is live. A true key means Latest without a key and
-- false means another delivery mode. A false entry leaves the record to Wire/Records.
-- Nil means the id is unknown or its define is not live yet.
local function learn(rt: Runtime, way: { any }, id: number): any
	local ids: Shapes.SaltTables, name = way[IDS], way[NAME]
	if id == 0 and name == "R" then
		way[KNOWN][0] = ANSWER
		return ANSWER
	end
	local global = if ids.Identity then id else ids.Dec[id]
	local ms: Shapes.MemberState? = if global ~= nil then Registry.IdMap(rt, "S2C")[global] else nil
	if ms == nil then
		return nil
	end
	local record, after = ms.Record, -1
	local kind, delivery = record.Kind, record.Options.Delivery
	if name == "B" or name == "V" then
		local ds = ms.Define
		if not ds.Live or ds.Mismatch then
			return nil
		elseif ds.LiveEpoch == (rt.GroupKey :: any).Current then
			after = if name == "B" then ds.LiveBSeq else ds.LiveVSeq
		end
	end
	local codec = if kind ~= "Call" and kind ~= "CallClient" then (record.Payload :: any).S2C else nil
	local entry: any = false
	if
		codec ~= nil
		and record.Delta == nil
		and delivery ~= "Unordered"
		and (delivery == "Reliable") == (name == "R" or name == "B")
		and Node.Own(codec)
	then
		local latest = delivery == "Latest" and (record.Options.LatestKey or true)
		local D = sibling("Dispatch")
		entry = { codec.Decode, codec.Arity, ms, not D.Leaf[codec._EncodeMode], latest, after }
	end
	way[KNOWN][id] = entry
	return entry
end

-- The runtime whose listener receive is calling. When that listener yields or fails,
-- left finishes the frame for it and changes turn, so receive stops if its thread
-- resumes later.
local calling: Runtime? = nil
local turn = 0
local function left(co: thread, ok: boolean, err: any)
	turn += 1
	local rt = calling :: Runtime
	calling = nil
	local D = sibling("Dispatch")
	D.Left(rt, co, ok, err)
	D.Run(rt, nil, nil, true)
end

-- Like Gate, receive can go straight from a remote argument to a listener. False leaves
-- the frame untouched for unicast or broadcast. At the first unknown record, parse
-- takes over for the rest of the frame.
local function receive(rt: Runtime, slot: number, f: buffer, handler: any): boolean
	local ways: { any } = (rt :: any)._Ways
	local way = ways[slot]
	if not way or way[STAMP] ~= (rt :: any)._FastEpoch or ways[SAMPLE] <= 1 or typeof(f) ~= "buffer" then
		return false
	end
	local state, len = way[STAGE], buffer.len(f)
	local fp, group, seq = way[FRAMING], way[GROUP], way[ORDER]
	local c, ending, single = 0, len, false
	if len == 0 or state.Count ~= 0 or way[READER].Buf ~= EMPTY_FRAME then
		return false
	end
	if group then
		local first = readu8(f, 0)
		if first ~= group then
			if first ~= group + SINGLE_RECORD or slot ~= 3 then
				return false
			end
			single = true
		end
		c = 1
	end
	if fp then
		local rx, dgram, status = way[RX], slot % 2 == 0, nil
		local prefix = c
		status, seq = Frame.Check(rx, fp, dgram, prefix, f)
		if status ~= FRAME.Ok then
			return false
		end
		status, c, ending = Frame.Open(rt.Crypto, rx, fp, dgram, prefix, f, seq)
		if status ~= FRAME.Ok then
			return false
		end
		ending += c
	end
	local counted, security = way[HEARD], way[SECURITY]
	counted.FramesIn += 1
	counted.BytesIn += len
	security.FramesIn += 1

	local r: Shapes.Reader = way[READER]
	r.Buf, r.Limit = f, ending
	r.HeapUsed = 0
	r.ServerTime = rt.ServerTimeNow
	local known, staged: { any }, i, kind = way[KNOWN], state.Staged, 0, way[KIND]
	local wrapped = slot > 2 and not single -- id, length and reference flag, then body
	while c < ending do
		local at, id, bodyEnd = c + 1, readu8(f, c), ending
		if id >= 0x80 then
			if at >= ending then
				break
			end
			id += (readu8(f, at) - 1) * 128
			at += 1
		end
		local entry = known[id]
		if entry == nil then
			entry = learn(rt, way, id)
		end
		if entry == ANSWER then
			local last = answer(rt, way, f, at + 1, ending, staged, i)
			if last == nil then
				break
			end
			i += 10
			state.Count, c = i, last
			continue
		end
		if not entry or seq <= entry[6] then
			break
		end
		if wrapped then
			local size = if at < ending then readu8(f, at) else 1
			at += 1
			if size >= 0x80 then
				local high = if at < ending then readu8(f, at) else 0x80
				if high >= 0x80 then
					break
				end
				size += (high - 1) * 128
				at += 1
			end
			bodyEnd = at + size // 2
			if size % 2 == 1 or bodyEnd > ending then
				break -- references or a truncated record
			end
			r.Limit = bodyEnd
		end
		local decode, arity, ms, latest = entry[1], entry[2], entry[3], entry[5]
		local out, before = i + 7, r.HeapUsed
		local ok, status, nextC = true, 0, 0
		if entry[4] then
			ok, status, nextC = pcall(decode, r, at, staged, out)
		else
			status, nextC = decode(r, at, staged, out)
		end
		if not ok or status ~= 0 or (slot > 2 and nextC ~= bodyEnd) then
			break -- retry with the full parser
		end
		local taken = true
		if latest then
			local value = staged[out]
			local key = if latest ~= true and type(value) == "table" then value[latest] else nil
			taken = LatestRx.AcceptLatest(rt, way[NAME], ms, nil, key, seq)
		end
		if taken then
			staged[i + 1], staged[i + 2], staged[i + 3] = kind, ms, nil
			staged[i + 4], staged[i + 5], staged[i + 6] = nextC - c, arity, r.HeapUsed - before
			i += 6 + arity
			state.Count = i
		else
			for k = out, out + arity - 1 do
				staged[k] = nil
			end
			Stats.Drop(rt, ms, "LatestOlder", nil)
		end
		c = nextC
	end
	if c < ending or (single and i == 0) then
		local cs = rt.Client :: ClientSession
		local p = private(cs)
		local epoch: number? = if slot > 2 then (rt.GroupKey :: any).Current else nil
		parse(rt, cs, p, way[NAME], slot > 2, way[IDS], f, c, ending - c, EMPTY_REFS, 0, seq, epoch, single, true)
		if slot < 3 and p.WantKeyframes then
			keyframes(rt, cs, p)
		end
		return true
	end
	ways[SAMPLE] -= 1
	r.Buf, r.Limit = EMPTY_FRAME, 0
	if i == 0 then
		return true
	end
	local use = way[USE]
	if Kept.Fresh ~= handler or not use then
		sibling("Dispatch").Run(rt)
		return true
	end
	-- Run listeners directly while dispatch can do without the runner, as in Gate.
	Kept.Fresh, Kept.Left, calling = nil, left, rt
	state.Active, state.Metered, state.Turn = true, 0, Kept.Turn
	local mine, stamp, own = turn, way[STAMP], i
	i = 0
	repeat
		local ms, n = staged[i + 2], staged[i + 5]
		if staged[i + 1] == replyKind then
			state.Cursor, state.CurMs = i + 6 + n, ms
			settle(rt, staged[i + 7], 0, staged[i + 9])
			i = state.Cursor
			continue
		end
		local plain = ms._Plain
		-- A listener can add a hook without disarming the client's sends.
		if
			(rt :: any)._FastEpoch ~= stamp
			or #use.Inbound ~= 0
			or staged[i + 1] ~= kind
			or n > 3
			or not (plain or ms.Value)
		then
			-- Events queued before the first subscription have separate kinds.
			break
		end
		state.Cursor, state.CurMs = i + 6 + n, ms
		local stats = ms.Stats
		stats.Received += 1
		stats.BytesIn += staged[i + 4]
		if not plain then
			Values.Apply(rt, ms, staged[i + 7])
		elseif plain.Connected then
			if plain.Once then
				plain._Conn:Disconnect()
			end
			local fn = plain.Callback
			if n == 1 then
				fn(staged[i + 7])
			elseif n == 2 then
				fn(staged[i + 7], staged[i + 8])
			elseif n == 0 then
				fn()
			else
				fn(staged[i + 7], staged[i + 8], staged[i + 9])
			end
		end
		if turn ~= mine then
			return true
		end
		i = state.Cursor
	until i >= own
	Kept.Left, calling = nil, nil
	if i >= state.Count and i <= 64 then
		for k = 1, i do
			staged[k] = nil
		end
		state.Cursor, state.Count, state.CurMs, state.Active = 0, 0, nil, false
	else
		sibling("Dispatch").Run(rt, nil, nil, true)
	end
	return true
end

-- Lane and control callbacks --------------------------------------------------
--- Kept calls this after the engine stopped a receive handler. If REKEY was in the lost
--- frame, the client never becomes ready. Frames that waited in the engine go first.
function Client.Cut(rt: Runtime): ()
	sibling("Dispatch").Forget(rt)
	local cs = session(rt)
	if cs.State == "Keyed" then
		rt.Scheduler.Delay(REKEY_CHECK, function()
			if cs.State == "Keyed" then
				Client.WantKeyframes(rt)
				Client.Keyframes(rt)
			end
		end)
	end
end

function Client.OnR(rt: Runtime, ...: any): ()
	watchdog(rt)
	if select("#", ...) ~= 1 or not receive(rt, 1, (...), Client.OnR) then
		unicast(rt, "R", ...)
	end
end

function Client.OnU(rt: Runtime, ...: any): ()
	watchdog(rt)
	if select("#", ...) ~= 1 or not receive(rt, 2, (...), Client.OnU) then
		unicast(rt, "U", ...)
	end
end

function Client.OnB(rt: Runtime, ...: any): ()
	watchdog(rt)
	if select("#", ...) ~= 1 or not receive(rt, 3, (...), Client.OnB) then
		broadcast(rt, "B", ...)
	end
end

function Client.OnV(rt: Runtime, ...: any): ()
	watchdog(rt)
	if select("#", ...) ~= 1 or not receive(rt, 4, (...), Client.OnV) then
		broadcast(rt, "V", ...)
	end
end

function Client.OnRekey(rt: Runtime, epoch: number, key32: buffer, bStart: number, vStart: number): ()
	local cs = session(rt)
	local p = private(cs)
	GroupKey.Install(rt, epoch, key32, bStart, vStart)
	forget(rt)
	if rt.Crypto ~= nil then
		local _, rx = GroupKey.ForEpoch(rt, epoch, "B", rt.Clock.Now())
		p.BKeyRx, p.BKeyLast = rx, bStart
	end
	if cs.State == "Keyed" then
		p.ReadyPending = true
	end
end

function Client.OnRehello(rt: Runtime, reason: number): ()
	local cs = session(rt)
	if not keyed(cs) then
		return
	end
	if reason == REHELLO_CRYPTO and rt.Crypto ~= nil then
		-- Try another MAC variant and check X25519 before spending a rekey attempt.
		Exchange.Rehello(rt, private(cs))
	end
	-- Both REHELLO and RESYNC start the server's cooldown.
	private(cs).ResyncAt = rt.Clock.Now()
	newKeySeries(rt)
end

--- Starts tracking frame send times in Sched/Phase on the first PHASE record.
function Client.OnPhase(rt: Runtime, seq8: number, stamp: number, doubles: number): ()
	local cs = session(rt)
	if not keyed(cs) then
		return
	end
	local phase = cs.Phase
	if phase == nil then
		cs.Phase = sibling("Phase").New(rt.Tab)
		return
	end
	local misses = sibling("Phase").OnRecord(phase, seq8, stamp, doubles, rt.Clock.Now())
	if misses ~= nil then
		phase[ANSWERS] += 1
		phase[MISSES] += misses
	end
end

function Client.OnQuarantined(rt: Runtime): ()
	rt.Signals.Quarantined:Fire()
end

function Client.OnDefines(rt: Runtime, entries: { any }): ()
	local cs = session(rt)
	local p = private(cs)
	local kManifest = p.KManifest
	if kManifest == nil or not keyed(cs) then
		return
	end
	local first = #cs.Manifest + 1
	for i, entry in entries do
		cs.Manifest[first + i - 1] = entry
	end
	Registry.MatchManifest(rt, entries, kManifest, first)
	forget(rt)
	local Hold = sibling("Hold")
	for _, ds in rt.DefineList do
		local slot = ds.Slot
		if slot ~= nil and slot >= first and not ds.Acked then
			local regranted: any = ds
			regranted._Revoked = nil -- new slot for the renewed grant
			Client.QueueAck(rt, ds)
			Hold.ClientRelease(rt, ds)
		end
	end
end

-- Revocation drops queued traffic immediately. Finish fragments in flight and keep call
-- replies. Earlier server records still need their ids, so a new grant gets a fresh
-- manifest slot.
local function purgeDefine(rt: Runtime, cs: ClientSession, ds: Shapes.DefineState)
	local Stream = sibling("Stream")
	local function revoked(s: Shapes.Stream, k: number): boolean
		local ms = s.Member[k]
		if ms == nil or ms.Define ~= ds then
			return false
		end
		if buffer.readu8(s.Buf, Stream.Start(s, k)) == 0 then
			-- The heap mirror tags a CallClient reply with its member. Revocation
			-- must still let the reply through.
			return false
		end
		Stats.Drop(rt, ms, Const.Drop.NotGranted)
		return true
	end
	local removed = Stream.Filter(cs.Rel, revoked) + Stream.Filter(cs.Dgram, revoked)
	-- Only Latest slots with an unsent update count as drops.
	removed += sibling("Datagram").DropDefine(rt, cs.Latest, ds, nil)
	if removed > 0 then
		sibling("Flush").MarkDirty(rt)
	end
end

function Client.OnRevoke(rt: Runtime, slots: { number }): ()
	local cs = session(rt)
	local manifest = cs.Manifest
	for _, slot in slots do
		for _, ds in rt.DefineList do
			if ds.Slot == slot then
				ds.Slot = nil
				ds.Acked = false
				ds.Live = false
				local revoked: any = ds
				revoked._Revoked = true
				Armed.Bump(rt)
				sibling("Rpc").Revoked(rt, ds, nil)
				purgeDefine(rt, cs, ds)
			end
		end
		if manifest[slot] ~= nil then
			manifest[slot] = TOMB
		end
	end
end

function Client.OnLive(rt: Runtime, slot: number, epoch: number, bSeq: number, vSeq: number): ()
	for _, ds in rt.DefineList do
		if ds.Slot == slot then
			ds.Live = true
			ds.LiveEpoch = epoch
			ds.LiveBSeq = bSeq
			ds.LiveVSeq = vSeq
			forget(rt)
			return
		end
	end
end

function Client.QueueAck(rt: Runtime, ds: Shapes.DefineState): ()
	local cs = session(rt)
	local slot = ds.Slot
	if slot == nil or ds.Acked or not keyed(cs) then
		-- Welcome queues acknowledgements for all matched defines after CONFIRM. Only
		-- later matches need a separate acknowledgement here.
		return
	end
	ds.Acked = true
	-- Wait for LIVE to give the starting sequence before accepting B or V records for a
	-- newly acknowledged define.
	ds.Live = false
	sibling("Records").WriteDefineAck(cs.Ctrl, { { Slot = slot, Status = if ds.Fits then 0 else 1 } })
	cs.WantFlush = true
	sibling("Flush").MarkDirty(rt)
end

function Client.State(rt: Runtime): Shapes.ClientSessionState
	return session(rt).State
end

function Client.WaitReady(rt: Runtime, timeout: number?): (boolean, string?)
	local cs = session(rt)
	if cs.State == "Ready" then
		return true, nil
	end
	if cs.State == "Rejected" then
		return false, cs.Rejected
	end
	if not coroutine.isyieldable() then
		return false, "Timeout"
	end
	local thread = coroutine.running()
	local waiter: Waiter = { Thread = thread, Timer = nil, Done = false }
	local p = private(cs)
	table.insert(p.Waiters, waiter)
	local scheduler = rt.Scheduler
	waiter.Timer = scheduler.Delay(timeout or Caps.ClientWaitReadyTimeout, function()
		if waiter.Done then
			return
		end
		waiter.Done = true
		local index = table.find(p.Waiters, waiter)
		if index ~= nil then
			table.remove(p.Waiters, index)
		end
		if coroutine.status(thread) == "suspended" then
			scheduler.Spawn(thread, false, "Timeout")
		end
	end)
	local ok, failure
	if rt.Watched == nil then
		ok, failure = coroutine.yield()
	else
		ok, failure = rt.Watched("Net.Client.WaitReady", function()
			waiter.Done = true
		end)
	end
	return ok == true, failure
end

link = function()
	if Exchange == nil then
		local exchange = require(script.Parent.Parent.Security.ClientExchange) :: any
		exchange.Link({ SendHello = sendHello, Finish = finishWelcome, Failed = welcomeFailed, Resync = resync })
		Exchange = exchange
	end
end

return Client
