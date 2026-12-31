--!strict
-- The server checks Hello before queuing key exchange work across Heartbeats. A rekey
-- replaces session keys but leaves limits and violation history in PlayerState.

local Shapes = require(script.Parent.Parent.Core.Shapes)
local Lazy = require(script.Parent.Parent.Core.Lazy)
local Const = require(script.Parent.Parent.Core.Const)
local Defaults = require(script.Parent.Parent.Core.Defaults)
local Version = require(script.Parent.Parent.Version)
local CryptoLink = require(script.Parent.Parent.Core.CryptoLink)
local Nonce = require(script.Parent.Parent.Core.Nonce)
local Plain = require(script.Parent.Parent.Wire.Plain)
local Handshake = require(script.Parent.Parent.Wire.Handshake)
local Ids = require(script.Parent.Parent.Wire.Ids)
local Registry = require(script.Parent.Parent.Schema.Registry)
local Log = require(script.Parent.Parent.Features.Log)
local PlayerState = require(script.Parent.PlayerState)
local Violations = require(script.Parent.Parent.Gate.Violations)
local Bucket = require(script.Parent.Parent.Gate.Bucket)
local Bank = require(script.Parent.Parent.Gate.Bank)
local Shield = require(script.Parent.Parent.Gate.Shield)
local Wake = require(script.Parent.Parent.Sched.Wake)

-- Link the signed handshake and frame functions when a runtime loads crypto.
local Frame = CryptoLink.Frame
local exchange: typeof(require(script.Parent.Parent.Security.ServerExchange)) = nil :: any

type Runtime = Shapes.Runtime
type ServerSession = Shapes.ServerSession

type Waiter = { Thread: thread, Timer: any, Done: boolean }

type HandshakeState = {
	Jobs: { ServerSession },
	Secret: buffer?,
	Public: buffer?,
	KeyJob: Shapes.X25519Job?,
	Closing: boolean,
	Waiters: { [Shapes.PlayerRef]: { Waiter } },
	-- The earliest deadline determines when to scan. Negative infinity forces a scan
	-- when the deadline is unknown.
	TimersAt: number,
	SweepAt: number,
}

local Caps = Defaults.Caps
local NOT_GRANTED = Const.Drop.NotGranted -- revoked records
local LANE = Const.LaneId
local UNSIGNED_GAP = Const.Wire.UnsignedGap
local WINDOW = Const.Wire.ReplayWindow
local MODE_OFF = Const.Mode.Off
local OK = Const.Status.Ok
local BAD_CONTROL = Const.Status.BadControl
-- Bit 1 reports a MAC kernel switch. CONFIRM defines no other bits.
local CONFIRM_KNOWN_BITS = Const.ConfirmFlags.MacSwitched
local REJECT_CRYPTO = Const.RejectReason.Crypto
local FLAGS = Const.SelfTestFlags
local FLAG_NO_MAC = FLAGS.NoMac
local CAPS_BLAKE3 = Const.HelloCaps.Blake3
local FLAG_ARX_FAILED = FLAGS.ArxFailed
-- Some devices normally report flags such as FlushToZero. Count only failed self-tests.
local SELF_TEST_FAILURES = FLAGS.MacFallback + FLAGS.NoMac + FLAGS.X25519Failed + FLAG_ARX_FAILED
-- Control records cannot fragment. Each entry takes up to 20 bytes in a single record.
local DEFINES_MOST = 512
local readu8 = buffer.readu8

local loaded, load = Lazy.Loaded, Lazy.Load
local function sibling(name: Lazy.Name): any
	return loaded[name] or load(name)
end

local Server = {}

local function hs(rt: Runtime): HandshakeState
	return rt.ServerHandshake :: HandshakeState
end

-- At -O2 the compiler can copy a small local function into every caller. Keeping these
-- functions on a table prevents that.
local Cold = {}

-- Idle frames skip the timer scan until the next deadline. Wake it whenever a deadline
-- can move earlier.
function Cold.WakeTimers(rt: Runtime)
	local state = rt.ServerHandshake :: HandshakeState?
	if state ~= nil then
		state.TimersAt = -math.huge
	end
	Wake.At(rt, -math.huge) -- also wakes queued handshake jobs
end

local function count(rt: Runtime, key: string, n: number?)
	local security = rt.Stats.Security
	security[key] = (security[key] or 0) + (n or 1)
end

local function laneOut(rt: Runtime, bytes: number)
	local stats = rt.Stats.Lanes.H
	if stats ~= nil then
		stats.FramesOut += 1
		stats.BytesOut += bytes
	end
end

function Cold.FireH(rt: Runtime, player: Shapes.PlayerRef, message: buffer)
	-- A player can leave before FireClient runs. A send error must not change the
	-- handshake decision.
	if pcall(rt.Transport.FireClient, "H", player, message) then
		laneOut(rt, buffer.len(message))
	end
end

local function newSession(rt: Runtime, player: Shapes.PlayerRef, now: number): ServerSession
	local Stream = sibling("Stream")
	local server = rt.Config.Server
	local session: ServerSession = {
		Player = player,
		State = "Connecting",
		Generation = 0,
		CreatedAt = now,
		ClientPub = nil,
		ClientPubKey = nil,
		ClientNonce = nil,
		ServerNonce = nil,
		Job = nil,
		WelcomeBytes = nil,
		WelcomeFiredAt = -math.huge,
		ConfirmDeadline = math.huge,
		HelloDeadline = now + server.HelloTimeout,
		RehelloPending = nil,
		Keys = nil,
		PrevKeys = nil,
		PrevUntil = 0,
		TxR = nil,
		TxU = nil,
		RxR = nil,
		RxU = nil,
		RSkipped = 0,
		PrevRxR = nil,
		PrevRxU = nil,
		IdsC2S = nil,
		IdsS2C = nil,
		Manifest = {},
		SlotOf = {},
		ManifestCtr = 0,
		KManifest = nil,
		Acks = {},
		NotRequired = {},
		RevokedAt = {},
		DrainComplete = false,
		Lossy = false,
		LossyUntil = 0,
		AmpMax = 1,
		RefAmpMax = 0,
		EstAt = 0,
		ReadyFired = false,
		Ctrl = Stream.New(),
		Rel = Stream.New(),
		Bulk = Stream.New(0),
		Dgram = Stream.New(0),
		Latest = {},
		Bucket = Bucket.New(server.OutboundBytesPerSecond, server.OutboundBurst, now, 1, -server.OutboundBurst),
		Reserve = Bucket.New(Caps.UnicastReserveMin, Caps.UnicastReserveBurst, now),
		BacklogBytes = 0,
		RpcOut = {},
		NextCorr = 0,
		Reasm = nil,
		FragRest = 0,
	}
	local private: any = session
	private._Queued = false
	private._Marked = false -- listed by Fanout.Mark in rt.Sched.Active
	private._HelloAt = now
	private._Hellos = 0
	private._Readies = 0
	private._HelloTimedOut = false
	private._ConfirmTimedOut = false
	private._CryptoRekey = false
	private._CryptoFailed = false
	return session
end

function Server.Init(rt: Runtime): ()
	rt.Sessions = {}
	local state: HandshakeState = {
		Jobs = {},
		Secret = nil,
		Public = nil,
		KeyJob = nil,
		Closing = false,
		Waiters = {},
		TimersAt = -math.huge,
		SweepAt = -math.huge,
	}
	rt.ServerHandshake = state
end

function Server.StartAll(rt: Runtime): ()
	for _, player in rt.Host.GetPlayers() do
		Server.Ensure(rt, player)
	end
end

local function countPlayers(rt: Runtime, delta: number)
	local sched = rt.Sched
	if sched ~= nil then
		sched.ActivePlayers += delta
	end
end

-- When a session starts loading again, a flush in progress must refresh its recipients
-- before sending broadcasts.
local function startsLoading(rt: Runtime)
	local sched = rt.Sched
	if sched ~= nil then
		sched.Loading = nil
	end
end

-- Broadcast charges depend on the list of established sessions. Route every state
-- change through this function to keep that list current.
local function setState(rt: Runtime, session: ServerSession, state: any)
	session.State = state
	if rt.Sched ~= nil then
		sibling("Budget").Moved(rt, session)
	end
end

function Server.Ensure(rt: Runtime, player: Shapes.PlayerRef): ServerSession?
	local existing = rt.Sessions[player]
	if existing ~= nil then
		return existing
	end
	-- A late callback must not recreate a session for a player who has left.
	if sibling("Lifecycle").IsTombstoned(rt, player) or not rt.Host.InPlayers(player) then
		return nil
	end
	local now = rt.Clock.Now()
	PlayerState.Ensure(rt, player)
	local session = newSession(rt, player, now)
	rt.Sessions[player] = session
	countPlayers(rt, 1)
	startsLoading(rt)
	sibling("Budget").Init(rt, session)
	-- A new session needs broadcast copies until its drain finishes.
	sibling("Hold").CopiesChanged(rt)
	Cold.WakeTimers(rt) -- HelloDeadline
	return session
end

local function dequeue(rt: Runtime, session: ServerSession)
	local private: any = session
	if not private._Queued then
		return
	end
	private._Queued = false
	local jobs = hs(rt).Jobs
	local index = table.find(jobs, session)
	if index ~= nil then
		table.remove(jobs, index)
	end
end

-- Only startup records with canonical ids can carry over to the next session.
local function dropOldSession(rt: Runtime, session: ServerSession)
	local Hold = sibling("Hold")
	local player = session.Player
	-- Restart partial records while the previous salt tables are still available.
	Hold.Rewind(rt, session)
	local private: any = session
	local dropped = Hold.DropQueued(rt, session.Ctrl, player) + Hold.DropQueued(rt, session.Dgram, player)
	if session.DrainComplete then
		dropped += Hold.DropQueued(rt, session.Rel, player)
		if session.Bulk ~= nil then
			dropped += Hold.DropQueued(rt, session.Bulk, player)
			private._BulkCanon = 0 -- indexed records discarded
		end
	end
	sibling("Datagram").Clear(rt, session.Latest)
	if dropped > 0 then
		count(rt, "RehandshakeDropped", dropped)
	end
	session.DrainComplete = false
	session.ReadyFired = false
	session.RehelloPending = nil
	sibling("Hold").CopiesChanged(rt) -- broadcast copies during the new drain
	Cold.WakeTimers(rt)
	-- The new drain restores values left incomplete under the previous keys.
	private._ValueFrag = nil
	-- Old fragments cannot complete. Dropping them releases their memory charge.
	sibling("Records").DropReassembly(rt, session)
	session.FragRest = 0 -- client restarts partial records
	sibling("Rpc").Rekeyed(rt, session.Player)
end

local function reportCrypto(rt: Runtime, ps: Shapes.PlayerState, player: Shapes.PlayerRef, what: string)
	local psPrivate: any = ps
	if psPrivate._CryptoReported then
		return
	end
	psPrivate._CryptoReported = true
	-- Forged self-test reports could flood the server log. Use hooks and counters
	-- instead of logging per player.
	rt.Signals.HandshakeFailed:Fire(player, "Crypto", what)
end

-- Crypto failure carries no strike. The earlier cooldown already limits replies.
function Cold.RejectCrypto(rt: Runtime, ps: Shapes.PlayerState, player: Shapes.PlayerRef, what: string)
	Cold.FireH(rt, player, Handshake.WriteReject(REJECT_CRYPTO))
	reportCrypto(rt, ps, player, what)
end

function Server.CryptoUnavailableText(rt: Runtime): string
	return exchange.CryptoUnavailableText(rt)
end

function Server.CryptoUnavailable(rt: Runtime): ()
	exchange.CryptoUnavailable(rt)
end

-- Frames queue in arrival order, so only the newest can tell us whether the queue
-- contains this key series.
local function heldFrames(ps: Shapes.PlayerState, session: ServerSession): boolean
	local q = ps.Inbound
	local n = q.Count
	return n > 0 and q.Entries[q.Head + n - 1].Generation == session.Generation
end

-- Hello and key exchange ------------------------------------------------------
function Server.OnHello(rt: Runtime, player: Shapes.PlayerRef, ...: any): ()
	local session = Server.Ensure(rt, player)
	if session == nil then
		return
	end
	local ps = PlayerState.Get(rt, player) :: Shapes.PlayerState
	local private: any = session
	private._Hellos += 1
	local n = select("#", ...)
	local hello = ...
	if n ~= 1 or typeof(hello) ~= "buffer" or not Handshake.HelloShape(hello) then
		private._Refused = "Malformed"
		Violations.Strike(rt, player, "Hello")
		return
	end
	local state = session.State
	if ps.Quarantined or state == "Quarantined" or state == "Closed" then
		return
	end
	-- A repeated Hello may cross Welcome in flight. Resend the cached response.
	local identity = buffer.readstring(hello, 10, 40)
	if identity == session.ClientPubKey then
		if state == "Await" then
			local now = rt.Clock.Now()
			local welcome = session.WelcomeBytes
			if welcome ~= nil and now - session.WelcomeFiredAt >= Caps.WelcomeRefireSeconds then
				session.WelcomeFiredAt = now
				count(rt, "WelcomeResent")
				Cold.FireH(rt, player, welcome)
			end
		end
		return
	end
	if hs(rt).Closing then
		private._Refused = "Closing"
		Cold.FireH(rt, player, Handshake.WriteReject(Const.RejectReason.Closing))
		return
	end
	-- Replies to the server's own REHELLO skip the cooldown for new keys.
	local now = rt.Clock.Now()
	local answering = ps.ExpectRehello
	if not answering and state == "Est" and heldFrames(ps, session) then
		-- A queued reliable frame may contain RESYNC and exempt this Hello from the
		-- charge. Wait for a retry after the backlog drains.
		return
	end
	if not answering and now - ps.LastNewKeyAt < Caps.NewKeyCooldown then
		private._Refused = "Cooldown"
		count(rt, "HelloCooldown")
		return
	end
	ps.LastNewKeyAt = now
	-- Apply the cooldown before rejecting Hello to limit the number of replies.
	if readu8(hello, 1) ~= Version.Protocol then
		private._Refused = "Version"
		Cold.FireH(rt, player, Handshake.WriteReject(Const.RejectReason.Version))
		local psPrivate: any = ps
		if not psPrivate._VersionReported then
			psPrivate._VersionReported = true
			rt.Signals.HandshakeFailed:Fire(player, "Version")
		end
		return
	end
	local psPrivate: any = ps
	local flags = readu8(hello, 2)
	-- All clients use the server's MAC suite. Without Blake3 a client cannot tag
	-- payloads of Blake3MinPayload bytes or more, or any frame in Blake3 mode.
	local noBlake3 = rt.Profile.Blake3 and bit32.band(readu8(hello, 3), CAPS_BLAKE3) == 0
	if bit32.band(flags, SELF_TEST_FAILURES) ~= 0 or noBlake3 then
		count(rt, "CryptoSelfTestFailed")
	end
	local what = if rt.Profile.Mode ~= MODE_OFF and exchange.CannotSeal(rt, hello)
		then "Server"
		elseif
			bit32.band(flags, FLAG_ARX_FAILED) ~= 0
			or (bit32.band(flags, FLAG_NO_MAC) ~= 0 and rt.Profile.Mode ~= MODE_OFF)
		then "SelfTest"
		elseif noBlake3 then "Blake3"
		elseif private._CryptoFailed then "Confirm"
		else nil
	if what ~= nil then
		private._Refused = `Crypto, {what}`
		Cold.RejectCrypto(rt, ps, player, what)
		return
	end
	-- The player's rekey limit survives every handshake. When the allowance runs out,
	-- allow one retry per cooldown so failed exchanges cannot lock the player out
	-- permanently. ServerExchange.ConfirmMacFailed requests a charged reply only while
	-- the player has a rekey left.
	local charged = if answering then psPrivate._ChargeRehello == true else session.ClientPubKey ~= nil
	if charged and not rt.Studio and ps.Rekeys >= Caps.ClientRekeysPerPlayer and now < ps.RekeyFreeAt then
		private._Refused = "Budget"
		Violations.Strike(rt, player, "HandshakeBudget")
		return
	end
	local jobs = hs(rt).Jobs
	if not private._Queued and #jobs >= Caps.HandshakeQueue then
		private._Refused = "Shed"
		count(rt, "HelloShed")
		-- The queue is full and the client gets no reply. Let its retry through after
		-- backoff.
		ps.LastNewKeyAt = -math.huge
		return
	end
	if charged then
		ps.Rekeys += 1
		ps.RekeyFreeAt = now + Caps.RehelloCooldown
	end
	ps.ExpectRehello = false
	psPrivate._ChargeRehello = false
	private._CryptoRekey = false
	if session.Keys ~= nil then
		dropOldSession(rt, session)
	end
	local pub = buffer.create(32)
	buffer.copy(pub, 0, hello, 10, 32)
	local nonce = buffer.create(8)
	buffer.copy(nonce, 0, hello, 42, 8)
	session.ClientPub = pub
	session.ClientNonce = nonce
	session.ClientPubKey = identity
	session.Job = nil
	session.WelcomeBytes = nil
	Bank.Close(rt.PlayerStates[session.Player])
	local frozen: any = rt
	setState(rt, session, "Keyx")
	-- The first accepted Hello fixes the profile and limits.
	frozen._ConfigFrozen = true
	startsLoading(rt)
	Cold.WakeTimers(rt)
	private._ClientWaitingWelcome = true
	private._HelloAt = now
	if not private._Queued then
		private._Queued = true
		table.insert(jobs, session)
	end
end

local function complete(rt: Runtime, session: ServerSession, shared: buffer, serverPub: buffer)
	local now = rt.Clock.Now()
	local kernels = rt.Crypto
	local player = session.Player
	local profile = rt.Profile
	local off = profile.Mode == MODE_OFF
	local serverNonce, keys, keyH
	if kernels ~= nil then
		serverNonce, keys, keyH = exchange.Keys(rt, session, shared, serverPub)
	else
		serverNonce, keys, keyH = Nonce.Bytes(rt, 16), Plain.SessionKeys(), nil
	end
	if session.Keys ~= nil then
		-- Frames in flight can still arrive under the previous keys during the grace
		-- period.
		session.PrevKeys = session.Keys
		session.PrevRxR = session.RxR
		session.PrevRxU = session.RxU
		session.PrevUntil = now + Const.Violation.RekeyGraceSeconds
	end
	session.Keys = keys
	local oldTxU = session.TxU
	session.TxR = Frame.NewTx(keys.S2C_R, LANE.R)
	local txU = Frame.NewTx(keys.S2C_U, LANE.U)
	if off or profile.PlainS2C then
		Plain.GoOn(txU, oldTxU, 2 * UNSIGNED_GAP)
	end
	session.TxU = txU
	session.RxR = Frame.NewRx(keys.C2S_R, LANE.R, WINDOW, true)
	Bank.Forget(rt.PlayerStates[player])
	session.RxU = Frame.NewRx(keys.C2S_U, LANE.U, WINDOW)
	session.RSkipped = 0
	-- Latest cannot compare sequence numbers across a rekey.
	sibling("Datagram").ResetPlayerRx(rt, player)
	local salt = profile.SaltIds and not off
	-- Clients choose inbound ids. Cache only registered ids to bound the table.
	session.IdsC2S = Ids.New(if salt then keys.IdsC2S else nil, Registry.IdMap(rt, "C2S"))
	session.IdsS2C = Ids.New(if salt then keys.IdsS2C else nil, Registry.IdMap(rt, "S2C"))
	session.ServerNonce = serverNonce
	session.Generation += 1
	table.clear(session.Manifest)
	table.clear(session.SlotOf)
	table.clear(session.Acks)
	table.clear(session.NotRequired)
	if not off then
		-- Off mode can still parse datagrams from the previous session. Keep revocation
		-- times so those records drop silently.
		table.clear(session.RevokedAt)
	end
	session.ManifestCtr = 0
	local retiredSlots: any = session
	retiredSlots._RevokedSlots = nil -- retired slots belong to the previous manifest
	retiredSlots._SlotSentAt = nil
	-- ManifestEntries fills Manifest, SlotOf, ManifestCtr and KManifest.
	local entries = Registry.ManifestEntries(rt, session)
	-- Release holds for defines the client never requires.
	sibling("Hold").Watch(rt, player)
	session.AmpMax = 1
	session.RefAmpMax = 0
	session.DrainComplete = false
	session.ReadyFired = false
	sibling("Hold").CopiesChanged(rt) -- new drain with no acknowledgements
	Cold.WakeTimers(rt) -- PrevUntil and ConfirmDeadline
	local body = Handshake.WelcomeBody(session.ManifestCtr, rt.Config.Server.Limits, entries)
	local welcome = Handshake.WriteWelcome(kernels, profile, serverPub, serverNonce, keyH, body)
	session.WelcomeBytes = welcome
	session.WelcomeFiredAt = now
	setState(rt, session, "Await")
	session.ConfirmDeadline = now + rt.Config.Server.ConfirmTimeout
	local private: any = session
	private._ConfirmTimedOut = false
	private._ClientWaitingWelcome = false
	Cold.FireH(rt, player, welcome)
end

local function advance(rt: Runtime, state: HandshakeState, session: ServerSession, deadline: number): boolean
	if rt.Profile.Mode == MODE_OFF then
		complete(rt, session, buffer.create(32), buffer.create(32))
		return true
	end
	return exchange.Advance(rt, state, session, deadline)
end

--- Runs queued exchanges in arrival order within one time budget per Heartbeat. A burst
--- of joins can delay other joins without stalling the server.
function Server.RunJobs(rt: Runtime, budgetSeconds: number): ()
	local state = hs(rt)
	local jobs = state.Jobs
	if #jobs == 0 then
		Shield.Handshakes(rt, rt.FrameNow, 0)
		if state.Public ~= nil or rt.Profile.Mode == MODE_OFF then
			return
		end
	end
	local cpu = rt.Clock.Steps or rt.Clock.Cpu
	local deadline = cpu() + budgetSeconds
	if state.Public == nil and rt.Profile.Mode ~= MODE_OFF and not exchange.StaticKeyReady(rt, state, deadline) then
		Wake.At(rt, -math.huge)
		return
	elseif #jobs == 0 then
		return
	end
	local first = true
	while #jobs > 0 do
		if not first and cpu() >= deadline then
			break
		end
		first = false
		local session = jobs[1]
		local ok, finished = pcall(advance, rt, state, session, deadline)
		if ok and not finished then
			break -- resume the ladder next Heartbeat
		end
		-- A strike during advance may already have removed this session.
		dequeue(rt, session)
		if not ok then
			-- A failed exchange must not block other joins. Return to Connecting so the
			-- client can retry.
			local private: any = session
			session.Job = nil
			if session.State ~= "Quarantined" and session.State ~= "Closed" then
				setState(rt, session, "Connecting")
			end
			session.ClientPubKey = nil
			private._Refused = "Exchange"
			Cold.WakeTimers(rt)
			Log.Once(
				rt,
				"FLUSH_ERROR|handshake",
				"FLUSH_ERROR",
				"Error",
				`Signet: a handshake job failed and was retried: {finished}`
			)
		end
	end
	Shield.Handshakes(rt, rt.FrameNow, #jobs)
	if #jobs > 0 then
		Wake.At(rt, -math.huge)
	end
end

local function ampOf(ds: Shapes.DefineState): (number, number)
	local amp, refAmp = 1, 0
	for _, member in ds.Record.Members do
		-- Schema/Define compiles at most one client send codec for an event, a Call
		-- request or a CallClient reply.
		local codec = member.Payload.C2S or member.Request.C2S or member.Response.C2S
		if codec ~= nil then
			local size = codec.Size
			if size.Amp > amp then
				amp = size.Amp
			end
			if size.RefAmp > refAmp then
				refAmp = size.RefAmp
			end
		end
	end
	return amp, refAmp
end

-- Defines that become visible during Await miss both Welcome and DEFINES.
local function sendMissedDefines(rt: Runtime, session: ServerSession)
	local missed: { Shapes.DefineState } = {}
	for _, ds in rt.DefineList do
		if session.SlotOf[ds] == nil and Registry.Visible(rt, session.Player, ds) then
			table.insert(missed, ds)
		end
	end
	if #missed > 0 then
		Server.SendDefines(rt, session, missed)
	end
end

-- Confirmation and acknowledgements -------------------------------------------
function Server.OnConfirm(rt: Runtime, session: ServerSession, nonce8: buffer, flags: number): number
	-- CONFIRM must be the first record in the first R frame after Welcome.
	if session.State ~= "Await" then
		return BAD_CONTROL
	end
	local serverNonce = session.ServerNonce
	if serverNonce == nil or buffer.len(nonce8) < Const.ConfirmNonceBytes then
		return BAD_CONTROL
	end
	if buffer.readstring(nonce8, 0, 8) ~= buffer.readstring(serverNonce, 0, 8) then
		return BAD_CONTROL
	end
	if bit32.band(flags, bit32.bnot(CONFIRM_KNOWN_BITS)) ~= 0 then
		return BAD_CONTROL -- only bit 1 is defined
	end
	local now = rt.Clock.Now()
	Cold.WakeTimers(rt)
	setState(rt, session, "Est")
	session.EstAt = now
	session.ConfirmDeadline = math.huge
	session.WelcomeBytes = nil
	-- A rekey ends Lossy unless the server lost frames under the new keys too. In that
	-- case the deferred REHELLO still applies.
	local private: any = session
	if private._LossGeneration ~= session.Generation then
		session.Lossy = false
		session.LossyUntil = 0
		private._RehelloDueAt = nil
	end
	sendMissedDefines(rt, session)
	sibling("Flush").MarkDirty(rt)
	return OK
end

function Server.OnDefineAck(rt: Runtime, session: ServerSession, acks: { { Slot: number, Status: number } }): number
	if session.State ~= "Est" then
		return BAD_CONTROL
	end
	local manifest = session.Manifest
	if #acks > #manifest then
		return BAD_CONTROL
	end
	-- Outside Studio a slot can be acknowledged only once. Validate the whole batch
	-- before committing any entry.
	local seen: { [number]: boolean } = {}
	for _, ack in acks do
		local slot, status = ack.Slot, ack.Status
		if type(slot) ~= "number" or manifest[slot] == nil or seen[slot] then
			return BAD_CONTROL
		elseif session.Acks[slot] ~= nil and not rt.Studio then
			return BAD_CONTROL -- Studio exception for reloads
		end
		if status ~= 0 and status ~= 1 then
			return BAD_CONTROL
		end
		seen[slot] = true
	end
	local player = session.Player
	Bank.Forget(rt.PlayerStates[player])
	local retired: { [number]: boolean }? = (session :: any)._RevokedSlots
	for _, ack in acks do
		local slot = ack.Slot
		local ds = manifest[slot]
		local before = session.Acks[slot]
		session.Acks[slot] = ack.Status
		if retired ~= nil and retired[slot] then
			-- A late acknowledgement counts but must not reopen a retired slot.
			continue
		end
		if ack.Status == 0 then
			session.NotRequired[ds] = nil
			sibling("Hold").CopiesChanged(rt)
			local open: any = session.Reasm
			if open ~= nil and session.RevokedAt[ds] ~= nil then
				-- The acknowledgement can overtake a fragmented record sent before
				-- revocation. Remember the new grant until reassembly finishes.
				open._Regranted = open._Regranted or {}
				open._Regranted[ds] = true
			end
			session.RevokedAt[ds] = nil -- new slot acknowledged
			local amp, refAmp = ampOf(ds)
			if amp > session.AmpMax then
				session.AmpMax = amp
			end
			if refAmp > session.RefAmpMax then
				session.RefAmpMax = refAmp
			end
			sibling("Hold").OnAck(rt, session, ds)
		else
			session.NotRequired[ds] = true
			if before == 0 then
				-- Records sent before the client reloads are no violation.
				session.RevokedAt[ds] = rt.Clock.Now()
			end
			local name = ds.Record.Name
			rt.Signals.HandshakeFailed:Fire(player, "Schema", name)
			Log.Throttled(
				rt,
				"SCHEMA_MISMATCH:" .. name,
				"SCHEMA_MISMATCH",
				"Warn",
				`Signet: {rt.Host.Name(player)} runs a different schema for {name} (server {ds.Record.HashHex}). Client and server must run the same definitions.`,
				name,
				player
			)
		end
	end
	return OK
end

function Server.Rehello(rt: Runtime, session: ServerSession, reason: number): ()
	local now = rt.Clock.Now()
	if session.State == "Est" then
		sibling("Records").WriteRehello(session.Ctrl, reason)
	elseif session.TxR ~= nil then
		-- Await and Keyx after Unquarantine need a frame containing only REHELLO.
		session.RehelloPending = reason
	end
	sibling("Hold").Undrain(rt, session)
	local private: any = session
	Cold.WakeTimers(rt)
	private._RehelloGeneration = session.Generation -- generation to replace
	local ps = PlayerState.Get(rt, session.Player)
	if ps ~= nil then
		ps.ExpectRehello = true
		ps.LastRehelloAt = now
	end
	sibling("Flush").MarkDirty(rt)
end

--- Processes RESYNC before the next Hello on the ordered transport. During cooldown the
--- request counts as throttled. Otherwise Hello can reuse queued traffic without a
--- second REHELLO.
function Server.OnResync(rt: Runtime, session: ServerSession, laneId: number, arrivedAt: number?): number
	local private: any = session
	if session.State ~= "Est" or (laneId ~= LANE.R and laneId ~= LANE.B) then
		return BAD_CONTROL
	elseif private._ResyncGeneration == session.Generation then
		return BAD_CONTROL
	end
	private._ResyncGeneration = session.Generation
	local ps = PlayerState.Get(rt, session.Player)
	if ps == nil then
		return OK
	end
	local at = if arrivedAt ~= nil then arrivedAt else rt.Clock.Now()
	if at - ps.LastRehelloAt < Caps.RehelloCooldown then
		count(rt, "Resync.Throttled")
		return OK
	end
	count(rt, "Resync.Honoured")
	sibling("Hold").Undrain(rt, session)
	Cold.WakeTimers(rt)
	private._RehelloGeneration = session.Generation
	ps.ExpectRehello = true
	ps.LastRehelloAt = at
	sibling("Flush").MarkDirty(rt)
	return OK
end

--- Suppresses missing state errors because lost reliable frames can contain control
--- records. Defer REHELLO during cooldown. Ignoring recovery must not extend the period
--- of silence.
function Server.OnInboundOverflow(rt: Runtime, session: ServerSession, now: number): string
	local private: any = session
	Cold.WakeTimers(rt) -- Lossy expiry and deferred REHELLO
	local ps = PlayerState.Get(rt, session.Player)
	local last = if ps ~= nil then ps.LastRehelloAt else -math.huge
	local generation = session.Generation
	if now - last >= Caps.RehelloCooldown then
		session.Lossy = true
		session.LossyUntil = now + Caps.LossySeconds
		private._LossGeneration = generation
		private._RehelloDueAt = nil
		Server.Rehello(rt, session, Const.Rehello.InboundOverflow)
		return "Rehello"
	end
	if private._RehelloDueAt ~= nil or private._RehelloGeneration ~= generation then
		session.Lossy = true
		session.LossyUntil = math.huge -- until Timers sends REHELLO
		private._LossGeneration = generation
		if private._RehelloDueAt == nil then
			private._RehelloDueAt = last + Caps.RehelloCooldown
		end
		return "Deferred"
	end
	if now - last < Caps.LossySeconds then
		session.Lossy = true
		local until_ = last + Caps.LossySeconds
		if session.LossyUntil < until_ then
			session.LossyUntil = until_
		end
		private._LossGeneration = generation
		return "Pending"
	end
	return "Ignored"
end

local function resumeWaiters(rt: Runtime, player: Shapes.PlayerRef, value: boolean)
	local waiters = hs(rt).Waiters
	local list = waiters[player]
	if list == nil then
		return
	end
	waiters[player] = nil
	local scheduler = rt.Scheduler
	for _, waiter in list do
		if not waiter.Done then
			waiter.Done = true
			if waiter.Timer ~= nil then
				scheduler.Cancel(waiter.Timer)
			end
			-- CancelOnTimeout can leave the waiting handler dead.
			if coroutine.status(waiter.Thread) == "suspended" then
				scheduler.Spawn(waiter.Thread, value)
			end
		end
	end
end

-- Readiness and define changes ------------------------------------------------
function Server.OnDrained(rt: Runtime, session: ServerSession): ()
	if session.ReadyFired or session.State == "Closed" then
		return
	end
	session.DrainComplete = true
	session.ReadyFired = true
	local player = session.Player
	local ps = PlayerState.Get(rt, player)
	local private: any = session
	local readies: number = private._Readies
	private._Readies = readies + 1
	if readies == 0 and private._HelloTimedOut then
		count(rt, "HelloLate") -- slow startup
	end
	local info = table.freeze({
		StartupDropped = if ps ~= nil then ps.StartupDropped else 0,
		Rekeyed = readies > 0,
		InboundLost = if ps ~= nil then ps.InboundLost else 0,
		HandshakeSeconds = rt.Clock.Now() - private._HelloAt,
	})
	-- A handler can call Net.Flush and finish this drain inside another player's frame.
	-- Do not charge the sender for that work.
	local dispatch = sibling("Dispatch")
	local started = dispatch.Unmetered(rt)
	rt.Signals.Ready:Fire(player, info)
	resumeWaiters(rt, player, true)
	dispatch.Metered(rt, started)
end

function Server.WaitReady(rt: Runtime, player: Shapes.PlayerRef, timeout: number?): boolean
	local session = rt.Sessions[player]
	if session ~= nil and session.ReadyFired then
		return true
	end
	if sibling("Lifecycle").IsTombstoned(rt, player) or not coroutine.isyieldable() then
		return false
	end
	if session == nil and not rt.Host.InPlayers(player) then
		return false
	end
	local thread = coroutine.running()
	local waiter: Waiter = { Thread = thread, Timer = nil, Done = false }
	local waiters = hs(rt).Waiters
	local list = waiters[player]
	if list == nil then
		list = {}
		waiters[player] = list
	end
	table.insert(list, waiter)
	if timeout ~= nil then
		local scheduler = rt.Scheduler
		waiter.Timer = scheduler.Delay(timeout, function()
			if waiter.Done then
				return
			end
			waiter.Done = true
			local current = waiters[player]
			if current ~= nil then
				local index = table.find(current, waiter)
				if index ~= nil then
					table.remove(current, index)
				end
				if #current == 0 then
					waiters[player] = nil
				end
			end
			if coroutine.status(thread) == "suspended" then
				scheduler.Spawn(thread, false)
			end
		end)
	end
	if rt.Watched ~= nil then
		return rt.Watched("Net.Server.WaitReady", function()
			waiter.Done = true
		end) == true
	end
	return coroutine.yield() == true
end

function Server.SendDefines(rt: Runtime, session: ServerSession, defineStates: { Shapes.DefineState }): ()
	if session.State ~= "Est" then
		-- Later handshakes include these defines in Welcome. Sessions in Await catch up
		-- at CONFIRM.
		return
	end
	local out = {}
	local private: any = session
	for _, ds in defineStates do
		local entry = if Registry.Visible(rt, session.Player, ds) then Registry.AddToManifest(rt, session, ds) else nil
		if entry ~= nil then
			-- Hold.Expire gives each new slot 30 seconds for acknowledgement. A renewed
			-- grant starts a fresh hold.
			session.NotRequired[ds] = nil
			local sentAt = private._SlotSentAt
			if sentAt == nil then
				sentAt = {}
				private._SlotSentAt = sentAt
			end
			sentAt[entry.Slot] = rt.Clock.Now()
			table.insert(out, entry)
		end
	end
	if #out > 0 then
		for i = 1, #out, DEFINES_MOST do
			local last = math.min(i + DEFINES_MOST - 1, #out)
			sibling("Records").WriteDefines(
				session.Ctrl,
				if #out <= DEFINES_MOST then out else table.move(out, i, last, 1, {})
			)
		end
		sibling("Flush").MarkDirty(rt)
		sibling("Hold").Watch(rt, session.Player)
	end
end

--- Retires a slot permanently and drops its records silently until the next grant. Keep
--- the first revocation time. A new grant needs a new slot and acknowledgement.
function Server.Revoke(rt: Runtime, session: ServerSession, ds: Shapes.DefineState): ()
	local slot = session.SlotOf[ds]
	Bank.Forget(rt.PlayerStates[session.Player])
	if slot ~= nil or session.RevokedAt[ds] == nil then
		session.RevokedAt[ds] = rt.Clock.Now()
	end
	if slot ~= nil then
		local private: any = session
		private._RevokedSlots = private._RevokedSlots or {}
		private._RevokedSlots[slot] = true
		session.SlotOf[ds] = nil
		session.NotRequired[ds] = true
		local state = session.State
		if session.TxR ~= nil and (state == "Est" or state == "Await" or state == "Quarantined") then
			sibling("Records").WriteRevoke(session.Ctrl, { slot })
			sibling("Flush").MarkDirty(rt)
		end
	end
	-- Startup traffic can predate the first slot. Clear it before a rejected caller
	-- resumes.
	local player = session.Player
	sibling("Hold").ReleaseDefine(rt, player, ds, NOT_GRANTED)
	sibling("Datagram").DropDefine(rt, session.Latest, ds, player)
	sibling("Rpc").Revoked(rt, ds, player)
end

local function handshakeFailed(rt: Runtime, session: ServerSession, reason: "HelloTimeout" | "ConfirmTimeout")
	local player = session.Player
	local private: any = session
	local hellos, refused = private._Hellos, private._Refused
	local detail = if reason == "ConfirmTimeout" then nil elseif hellos == 0 then "NoHello" else refused
	rt.Signals.HandshakeFailed:Fire(player, reason, detail)
	local what, level: "Info" | "Warn" = "did not confirm the Welcome within ConfirmTimeout", "Warn"
	if reason == "HelloTimeout" then
		count(rt, "HelloTimeouts")
		local seconds = math.floor(rt.Clock.Now() - session.CreatedAt)
		if hellos > 0 then
			what = `sent {hellos} Hello(s) in {seconds} s, none accepted (last refusal: {refused or "none"})`
		else
			what, level = `sent no Hello in {seconds} s (its client has not started Signet yet)`, "Info"
		end
	else
		count(rt, "ConfirmTimeouts")
	end
	Log.Emit(
		rt,
		"HANDSHAKE_TIMEOUT",
		level,
		`Signet: {rt.Host.Name(player)} ({rt.Host.UserId(player)}) {what}; the session is kept (KickOnTimeout opts into a kick)`,
		nil,
		player
	)
	-- A loading screen or a slow device can cause a timeout, so kicks are optional.
	if rt.Config.Server.KickOnTimeout then
		pcall(rt.Host.Kick, player, rt.Config.Server.KickMessage)
	end
end

-- Timers and session cleanup --------------------------------------------------
@native
function Server.Timers(rt: Runtime, now: number): ()
	local handshake = hs(rt)
	if now < handshake.TimersAt then
		Wake.At(rt, handshake.TimersAt)
		sibling("Lifecycle").RefreshOwner(rt, now)
		return
	end
	local sweep = now >= handshake.SweepAt
	if sweep then
		handshake.SweepAt = now + Caps.PresenceSeconds
	end

	local soonest = if next(rt.Sessions) ~= nil then handshake.SweepAt else math.huge
	-- A REHELLO or timeout handler can wake Timers during the scan by setting the
	-- deadline to negative infinity.
	handshake.TimersAt = math.huge
	for player, session in rt.Sessions do
		if sweep and not rt.Host.InPlayers(player) then
			-- A PlayerRemoving listener that hung took Signet's down with it.
			sibling("Lifecycle").PlayerRemoving(rt, player)
			continue
		end
		local private: any = session
		local state = session.State
		if state == "Connecting" then
			if not private._HelloTimedOut then
				if now >= session.HelloDeadline then
					private._HelloTimedOut = true
					handshakeFailed(rt, session, "HelloTimeout")
				elseif session.HelloDeadline < soonest then
					soonest = session.HelloDeadline
				end
			end
		elseif state == "Await" then
			if not private._ConfirmTimedOut then
				if now >= session.ConfirmDeadline then
					private._ConfirmTimedOut = true
					handshakeFailed(rt, session, "ConfirmTimeout")
				elseif session.ConfirmDeadline < soonest then
					soonest = session.ConfirmDeadline
				end
			end
		end
		local due = private._RehelloDueAt
		if due ~= nil and now >= due then
			-- Send a deferred REHELLO only if the keys for the lost frames are still
			-- current.
			private._RehelloDueAt = nil
			if
				session.Lossy
				and private._LossGeneration == session.Generation
				and (state == "Est" or state == "Await")
			then
				session.LossyUntil = now + Caps.LossySeconds
				Server.Rehello(rt, session, Const.Rehello.InboundOverflow)
			elseif session.LossyUntil == math.huge then
				session.LossyUntil = now
			end
		end
		if session.Lossy and now >= session.LossyUntil then
			session.Lossy = false
		end
		if session.PrevKeys ~= nil and now >= session.PrevUntil then
			session.PrevKeys = nil
			session.PrevRxR = nil
			session.PrevRxU = nil
		end
		local rehelloAt = private._RehelloDueAt
		if rehelloAt ~= nil and rehelloAt < soonest then
			soonest = rehelloAt
		end
		if session.Lossy and session.LossyUntil < soonest then
			soonest = session.LossyUntil
		end
		if session.PrevKeys ~= nil and session.PrevUntil < soonest then
			soonest = session.PrevUntil
		end
	end
	if handshake.TimersAt ~= -math.huge then
		handshake.TimersAt = soonest
	end
	Wake.At(rt, handshake.TimersAt)
	sibling("Lifecycle").RefreshOwner(rt, now)
end

function Server.Close(rt: Runtime, player: Shapes.PlayerRef): ()
	sibling("Lifecycle").Tombstone(rt, player)
	local session = rt.Sessions[player]
	if session ~= nil then
		-- Rpc.Rekeyed needs the session to settle outbound calls. Remove it afterwards.
		sibling("Rpc").Rekeyed(rt, player)
		setState(rt, session, "Closed")
		Bank.Close(rt.PlayerStates[player])
		dequeue(rt, session)
		session.Job = nil
		session.WelcomeBytes = nil
		rt.Sessions[player] = nil
		countPlayers(rt, -1)
		-- No list of broadcast recipients may retain the closed session.
		sibling("Hold").CopiesChanged(rt)
	end
	resumeWaiters(rt, player, false)
end

function Server.Quarantine(rt: Runtime, session: ServerSession): ()
	if session.State == "Closed" then
		return
	end
	setState(rt, session, "Quarantined")
	Bank.Close(rt.PlayerStates[session.Player])
	dequeue(rt, session)
	session.Job = nil
	if session.TxR ~= nil then
		sibling("Records").WriteQuarantined(session.Ctrl)
		sibling("Flush").MarkDirty(rt)
	end
end

-- Until REHELLO arrives the client still sends R frames under its previous keys. Drop
-- those frames without a strike.
local function renew(rt: Runtime, session: ServerSession, reason: number)
	local private: any = session
	setState(rt, session, "Keyx")
	Bank.Close(rt.PlayerStates[session.Player])
	private._CryptoRekey = true
	Server.Rehello(rt, session, reason)
end

--- Drops records queued under the previous schema after a reload. Even a revoked define
--- can have records in flight. A fresh handshake supplies the new layout unless an
--- exchange already under way includes it.
function Server.Redefined(rt: Runtime, session: ServerSession, ds: Shapes.DefineState): ()
	local Hold = sibling("Hold")
	local known = session.SlotOf[ds] ~= nil or session.RevokedAt[ds] ~= nil
	if known and (session.State == "Est" or session.State == "Await") then
		renew(rt, session, Const.Rehello.Redefined)
		Hold.Rewind(rt, session)
	end
	Hold.ReleaseDefine(rt, session.Player, ds, Const.Drop.Rehandshake)
	sibling("Rpc").Revoked(rt, ds, session.Player, `{ds.Record.Name} was reloaded with another schema`)
end

function Server.Unquarantine(rt: Runtime, session: ServerSession): ()
	if session.State ~= "Quarantined" then
		return
	end
	sibling("Hold").CopiesChanged(rt) -- broadcast copies until ready again
	startsLoading(rt)
	Cold.WakeTimers(rt)
	local private: any = session
	if session.Keys ~= nil and not private._ClientWaitingWelcome then
		renew(rt, session, Const.Rehello.Unquarantine)
	else
		-- A client without keys or already waiting for Welcome cannot read REHELLO.
		-- Allow its next Hello through.
		if session.Keys ~= nil then
			private._CryptoRekey = true
		end
		setState(rt, session, "Connecting")
		session.ClientPubKey = nil
		session.HelloDeadline = rt.Clock.Now() + rt.Config.Server.HelloTimeout
		local ps = PlayerState.Get(rt, session.Player)
		if ps ~= nil then
			ps.LastNewKeyAt = -math.huge
		end
	end
end

function Server.ConfirmMacFailed(rt: Runtime, session: ServerSession): ()
	if exchange ~= nil then
		exchange.ConfirmMacFailed(rt, session)
	end
end

--- Preserves queued exchanges when undoing a failed Start.
function Server.Stop(rt: Runtime, undo: boolean?): ()
	local state = rt.ServerHandshake :: HandshakeState?
	if state == nil then
		return
	end
	local players = {}
	for player in state.Waiters do
		table.insert(players, player)
	end
	for _, player in players do
		resumeWaiters(rt, player, false)
	end
	if not undo then
		table.clear(state.Jobs)
	end
end

-- A loaded CryptoLink calls back immediately, so register only after defining the local
-- callbacks.
CryptoLink.On(function()
	exchange = require(script.Parent.Parent.Security.ServerExchange) :: any
	exchange.Link(
		Server,
		{ Complete = complete, Count = count, Wake = Cold.WakeTimers, State = setState, Report = reportCrypto }
	)
end)

return Server
