--!nonstrict
-- Fake peers and clocks isolate session transitions and gate decisions.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Signet = ReplicatedStorage.Packages.Signet
local Const = require(Signet.Core.Const)
local Defaults = require(Signet.Core.Defaults)
local Signal = require(Signet.Core.Signal)

local Fakes = {}
Fakes.Calls = {} :: { [string]: { any } }

local function record(name: string, ...: any)
	local list = Fakes.Calls[name]
	if list == nil then
		list = {}
		Fakes.Calls[name] = list
	end
	table.insert(list, table.pack(...))
end

function Fakes.Count(name: string): number
	local list = Fakes.Calls[name]
	return if list then #list else 0
end

function Fakes.Last(name: string): any
	local list = Fakes.Calls[name]
	return if list then list[#list] else nil
end

local nextKeyId = 1000

function Fakes.Key(id: number?): buffer
	local b = buffer.create(32)
	if id == nil then
		nextKeyId += 1
		id = nextKeyId
	end
	buffer.writeu32(b, 0, id :: number)
	return b
end

function Fakes.KeyId(key: buffer): number
	return buffer.readu32(key, 0)
end

function Fakes.DecoyId(key: buffer): number
	return bit32.bxor(Fakes.KeyId(key), 0x0DEC0DE0)
end
Fakes.Hidden = setmetatable({}, { __mode = "k" }) :: { [any]: buffer }

local function fnv(s: string): number
	local h = 2166136261
	for i = 1, #s do
		h = bit32.bxor(h, string.byte(s, i))
		h = (h * 16777619) % 4294967296
	end
	return h
end
Fakes.Hash = fnv

--- Builds a fake frame with an optional epoch byte, a u16 sequence, the payload and a
--- u32 key id as the tag.
function Fakes.Seal(key: buffer, seq: number, payload: string?, epoch: number?): buffer
	payload = payload or ""
	local prefix = if epoch then 1 else 0
	local b = buffer.create(prefix + 2 + #payload + 4)
	if epoch then
		buffer.writeu8(b, 0, epoch)
	end
	buffer.writeu16(b, prefix, seq)
	buffer.writestring(b, prefix + 2, payload)
	buffer.writeu32(b, prefix + 2 + #payload, Fakes.KeyId(key))
	return b
end

--- Returns a payload starting with 0x00 and the CONFIRM control byte.
function Fakes.ConfirmPayload(): string
	return string.char(0, Const.Ctrl.Confirm) .. string.rep("\0", 9)
end

local function pubOf(secret: buffer): buffer
	local pub = buffer.create(32)
	buffer.writeu32(pub, 0, fnv("pub" .. buffer.tostring(secret)))
	-- Keep bit 255 clear and the value well below p so the key is canonical.
	buffer.writeu8(pub, 31, 0x10)
	return pub
end

local function shared(secret: buffer, peer: buffer): buffer?
	local a, b = buffer.tostring(pubOf(secret)), buffer.tostring(peer)
	if buffer.readu8(peer, 0) == 1 and buffer.tostring(peer) == "\1" .. string.rep("\0", 31) then
		return nil
	end
	if a > b then
		a, b = b, a
	end
	local out = buffer.create(32)
	buffer.writeu32(out, 0, fnv(a .. b))
	buffer.writeu8(out, 4, 7)
	return out
end
Fakes.PubOf = pubOf
Fakes.LowOrderKey = function(): buffer
	local b = buffer.create(32)
	buffer.writeu8(b, 0, 1)
	return b
end

local F = {}
Fakes.Modules = F

local function stream(): any
	return {
		Buf = buffer.create(0),
		Cap = 0,
		N = 0,
		Refs = {},
		RefN = 0,
		RefCommitted = 0,
		Count = 0,
		Ends = {},
		RefEnds = {},
		Prio = {},
		Born = {},
		Member = {},
		Head = 1,
		HeadOff = 0,
		HeadRef = 0,
		Gen = {},
		GenericLeft = 0,
		Heap = 0,
		Hwm = 0,
		HwmAt = 0,
		_Records = {},
	}
end
Fakes.NewStream = stream

local function push(s: any, rec: any, member: any?)
	table.insert(s._Records, rec)
	s.Count += 1
	s.Member[s.Count] = member
	s.N += 8
end
Fakes.PushRecord = push

local function defaults()
	F.Frame.NewTx = function(key, laneId)
		return { Key = key, LaneId = laneId, Seq = 0 }
	end
	F.Frame.NewRx = function(key, laneId, window)
		return { Key = key, LaneId = laneId, Last = 0, Highest = 0, Ring = {}, Window = window }
	end
	F.Frame.Overhead = function(profile, dgram, prefix)
		if profile.Mode == Const.Mode.Off then
			return if dgram then 2 else 0
		end
		return prefix + 2 + profile.TagBytes
	end
	F.Frame.Check = function(rx, _profile, dgram, prefix, f, skipped)
		record("Frame.Check", skipped)
		if buffer.len(f) < prefix + 6 then
			return Const.Frame.Short, 0
		end
		local seq = buffer.readu16(f, prefix)
		if dgram then
			if seq < 1 or seq <= rx.Highest - rx.Window then
				return Const.Frame.Old, seq
			end
			if rx.Ring[seq % rx.Window + 1] == seq then
				return Const.Frame.Duplicate, seq
			end
		elseif seq <= rx.Last then
			return Const.Frame.Replay, seq
		end
		return Const.Frame.Ok, seq
	end
	-- Match Security/Frame so the client's canary skips frames tagged with Blake3.
	F.Frame.UsesBlake3 = function(profile, prefix, len)
		return profile.Blake3 == true and (prefix == 1 or len >= Const.Wire.Blake3MinPayload)
	end
	F.Frame.Decoy = function(_kernels, key)
		return Fakes.Key(Fakes.DecoyId(key))
	end
	F.Frame.Hide = function(state, decoy)
		Fakes.Hidden[state] = Fakes.Hidden[state] or state.Key
		state.Key = decoy
	end
	F.Frame.DecoyOpens = function(_kernels, rx, _profile, _dgram, prefix, f, _seq)
		record("Frame.DecoyOpens", rx)
		local len = buffer.len(f)
		return len >= prefix + 6 and buffer.readu32(f, len - 4) == Fakes.DecoyId(rx.Key)
	end
	-- Seal with the key behind the hidden state. The fake writers already record the
	-- payload.
	F.Frame.Seal = function(_kernels, tx, _profile, _dgram, prefix, epoch)
		tx.Seq += 1
		record("Frame.Seal", tx, tx.Seq)
		return Fakes.Seal(Fakes.Hidden[tx] or tx.Key, tx.Seq, "sealed", if prefix == 1 then epoch else nil)
	end
	F.Frame.Open = function(kernels, rx, _profile, dgram, prefix, f, seq)
		record("Frame.Open", kernels, rx, seq)
		local len = buffer.len(f)
		local tag = buffer.readu32(f, len - 4)
		local broken = type(kernels) == "table" and type(kernels.Poly1305) == "table" and kernels.Poly1305.Broken
		if broken or tag ~= buffer.readu32(rx.Key, 0) then
			return Const.Frame.Mac, 0, 0
		end
		if dgram then
			rx.Ring[seq % rx.Window + 1] = seq
			rx.Highest = math.max(rx.Highest, seq)
		else
			rx.Last = seq
		end
		return Const.Frame.Ok, prefix + 2, len - prefix - 6
	end

	F.X25519.SecretFromSeed = function(seed)
		local b = buffer.create(32)
		buffer.copy(b, 0, seed, 0, 32)
		return b
	end
	F.X25519.PublicKey = function(secret)
		return pubOf(secret)
	end
	F.X25519.Shared = function(secret, peer)
		return shared(secret, peer)
	end
	F.X25519.NewJob = function(secret, peer, kind)
		record("X25519.NewJob", secret, peer, kind)
		return { Done = false, Result = nil, Private = { Remaining = Fakes.JobSteps, Secret = secret, Peer = peer } }
	end
	F.X25519.Step = function(job, deadline, cpu)
		record("X25519.Step", deadline)
		if job.Done then
			return true
		end
		local p = job.Private
		repeat
			p.Remaining -= 1
			if p.Remaining <= 0 then
				job.Done = true
				job.Result = if p.Peer then shared(p.Secret, p.Peer) else pubOf(p.Secret)
				return true
			end
		until cpu() >= deadline
		return false
	end
	F.X25519.AllZero = function(b)
		return buffer.tostring(b) == string.rep("\0", 32)
	end
	F.X25519.IsCanonical = function(b, off)
		local top = buffer.readu8(b, off + 31)
		if top >= 0x80 then
			return false
		end
		if top ~= 0x7F then
			return true
		end
		for i = off + 1, off + 30 do
			if buffer.readu8(b, i) ~= 0xFF then
				return true
			end
		end
		return buffer.readu8(b, off) < 0xED
	end

	F.KeySchedule.Transcript = function(version, profileByte, userId, clientPub, serverPub, clientNonce, serverNonce)
		local s = string.pack("<BBd", version, profileByte, userId)
			.. buffer.tostring(clientPub)
			.. buffer.tostring(serverPub)
			.. buffer.tostring(clientNonce)
			.. buffer.tostring(serverNonce)
		return buffer.fromstring(s)
	end
	F.KeySchedule.Master = function(_kernels, sharedKey, transcript)
		return Fakes.Key(fnv(buffer.tostring(sharedKey) .. buffer.tostring(transcript)))
	end
	F.KeySchedule.Session = function(_kernels, master)
		local id = Fakes.KeyId(master)
		local function k(i)
			return Fakes.Key((id + i * 7919) % 4294967296)
		end
		return {
			C2S_R = k(1),
			C2S_U = k(2),
			S2C_R = k(3),
			S2C_U = k(4),
			S2C_H = k(5),
			IdsC2S = k(6),
			IdsS2C = k(7),
			Master = master,
		}
	end
	F.KeySchedule.Manifest = function(_kernels, master, ctr)
		return Fakes.Key((Fakes.KeyId(master) + 100 + ctr) % 4294967296)
	end
	F.KeySchedule.Group = function(_kernels, epoch, g32)
		local id = Fakes.KeyId(g32)
		return {
			Epoch = epoch,
			G = g32,
			B = Fakes.Key((id + 1) % 4294967296),
			V = Fakes.Key((id + 2) % 4294967296),
			Perm = buffer.create(16),
		}
	end

	local drbgCounter = 0
	F.Drbg.Bytes = function(_d, n)
		drbgCounter += 1
		local b = buffer.create(n)
		for i = 0, n - 1 do
			buffer.writeu8(b, i, (drbgCounter * 31 + i * 7) % 256)
		end
		if n >= 4 then
			buffer.writeu32(b, 0, 50000 + drbgCounter)
		end
		return b
	end
	F.Drbg.U32 = function()
		-- A draw of 0.5 makes the backoff jitter factor exactly 1.
		return 2147483648
	end
	F.Drbg.Reseed = function(_d, data)
		record("Drbg.Reseed", data)
	end

	F.Select.Flags = table.freeze({
		MacFallback = 1,
		NoMac = 2,
		X25519Failed = 4,
		NotNearest = 8,
		FusedMod = 16,
		FlushToZero = 32,
		SaturatingU32 = 64,
		ArxFailed = 128,
	})
	F.Select.NextMac = function(_crypto)
		record("Select.NextMac")
		return Fakes.NextMac
	end
	F.Select.SelfTest = function(_kernels, options)
		record("Select.SelfTest", options)
		return { Ok = true, Flags = 0, X25519 = not Fakes.X25519Broken }
	end
	F.Select.Kernels = function(kind)
		return { Kind = kind }
	end

	F.Handshake.WriteHello = function(pub, nonce8, flags, caps)
		local b = buffer.create(Const.HelloLength)
		buffer.writeu8(b, 0, Const.Msg.Hello)
		buffer.writeu8(b, 1, 1)
		buffer.writeu8(b, 2, flags or 0)
		buffer.writeu8(b, 3, caps or 0)
		if pub then
			buffer.copy(b, 10, pub, 0, 32)
		end
		buffer.copy(b, 42, nonce8, 0, 8)
		return b
	end
	F.Handshake.ProfileByte = function(profile)
		return profile.Byte
	end
	-- The server's shape check runs for real, so the specs test it and not a copy.
	F.Handshake.HelloShape = Fakes.HelloShape
	F.Handshake.WelcomeBody = function(ctr, limits, entries)
		table.insert(Fakes.Bodies, { ManifestCtr = ctr, Limits = limits, Entries = entries })
		local b = buffer.create(4)
		buffer.writeu32(b, 0, #Fakes.Bodies)
		return b
	end
	-- The fake Welcome starts with type 2, the profile byte, a 32-byte public key, a
	-- 16-byte nonce and a u32 S2C_H id before the body.
	F.Handshake.WriteWelcome = function(_kernels, profile, serverPub, serverNonce, keyH, body)
		record("Handshake.WriteWelcome", profile, serverPub, serverNonce, keyH)
		local b = buffer.create(54 + buffer.len(body))
		buffer.writeu8(b, 0, Const.Msg.Welcome)
		buffer.writeu8(b, 1, profile.Byte)
		buffer.copy(b, 2, serverPub, 0, 32)
		buffer.copy(b, 34, serverNonce, 0, 16)
		buffer.writeu32(b, 50, if keyH then Fakes.KeyId(keyH) else 0)
		buffer.copy(b, 54, body, 0, buffer.len(body))
		return b
	end
	F.Handshake.ReadWelcome = function(b)
		if buffer.len(b) < 54 or buffer.readu8(b, 0) ~= Const.Msg.Welcome then
			return nil
		end
		local pub = buffer.create(32)
		buffer.copy(pub, 0, b, 2, 32)
		local nonce = buffer.create(16)
		buffer.copy(nonce, 0, b, 34, 16)
		return { Profile = Fakes.Profile(buffer.readu8(b, 1)), ServerPub = pub, ServerNonce = nonce, Frame = b }
	end
	F.Handshake.OpenWelcomeBody = function(kernels, header, keyH)
		record("Handshake.OpenWelcomeBody", kernels, keyH)
		local f = header.Frame
		local want = buffer.readu32(f, 50)
		local got = if keyH then Fakes.KeyId(keyH) else 0
		local broken = type(kernels) == "table" and type(kernels.Poly1305) == "table" and kernels.Poly1305.Broken
		if want ~= got or broken then
			return nil
		end
		local body = buffer.create(buffer.len(f) - 54)
		buffer.copy(body, 0, f, 54, buffer.len(f) - 54)
		return body
	end
	F.Handshake.ReadWelcomeBody = function(body)
		return Fakes.Bodies[buffer.readu32(body, 0)]
	end
	F.Handshake.WriteReject = function(reason)
		local b = buffer.create(3)
		buffer.writeu8(b, 0, Const.Msg.Reject)
		buffer.writeu8(b, 1, reason)
		buffer.writeu8(b, 2, 1)
		return b
	end
	F.Handshake.ReadReject = function(b)
		return buffer.readu8(b, 1), buffer.readu8(b, 2)
	end

	F.Ids.New = function(key, known)
		return { Identity = key == nil, Keys = {}, Enc = {}, Dec = {}, Known = known, _Key = key }
	end

	F.Records.WriteConfirm = function(s, nonce8, flags)
		push(s, { Type = "Confirm", Nonce = buffer.tostring(nonce8), Flags = flags })
	end
	F.Records.WriteRekey = function(s, epoch, key32, bStart, vStart)
		push(s, { Type = "Rekey", Epoch = epoch, Key = key32, BStart = bStart, VStart = vStart })
	end
	F.Records.WriteDefines = function(s, entries)
		push(s, { Type = "Defines", Entries = entries })
	end
	F.Records.WriteDefineAck = function(s, acks)
		push(s, { Type = "DefineAck", Acks = acks })
	end
	F.Records.WriteRehello = function(s, reason)
		push(s, { Type = "Rehello", Reason = reason })
	end
	F.Records.WriteQuarantined = function(s)
		push(s, { Type = "Quarantined" })
	end
	F.Records.WriteResync = function(s, laneId)
		record("Records.WriteResync", laneId)
		push(s, { Type = "Resync", Lane = laneId })
	end
	F.Records.WriteRevoke = function(s, slots)
		push(s, { Type = "Revoke", Slots = table.clone(slots) })
	end
	F.Records.WritePhase = function(s, seq8, stamp, doubles)
		push(s, { Type = "Phase", Seq = seq8, Stamp = stamp, Doubles = doubles })
	end
	F.Records.DropReassembly = function(_rt, session)
		record("Records.DropReassembly", session)
		session.Reasm = nil
		session._ReasmB = nil
	end
	F.Records.Parse = function(rt, ctx, start, stop)
		record("Records.Parse", ctx.Lane, ctx.Direction, ctx.Broadcast, ctx.Epoch, ctx.Seq, start, stop, ctx.Player)
		if Fakes.OnParse then
			return Fakes.OnParse(rt, ctx, start, stop)
		end
		return Const.Status.Ok
	end

	F.Registry.ManifestEntries = function(_rt, session)
		record("Registry.ManifestEntries", session)
		for slot, entry in Fakes.Entries do
			if entry.Define ~= nil then
				session.Manifest[slot] = entry.Define
				session.SlotOf[entry.Define] = slot
			end
		end
		return Fakes.Entries
	end
	F.Registry.AddToManifest = function(_rt, session, ds)
		if session.SlotOf[ds] ~= nil then
			return nil
		end
		local slot = #session.Manifest + 1
		session.Manifest[slot] = ds
		session.SlotOf[ds] = slot
		return { Define = ds, Slot = slot }
	end
	F.Registry.Visible = function()
		return true
	end
	F.Registry.IdMap = function(_rt, dir)
		return { _Dir = dir }
	end
	F.Registry.MatchManifest = function(_rt, entries, kManifest, firstSlot)
		record("Registry.MatchManifest", entries, kManifest, firstSlot)
		if firstSlot == 1 then
			_rt.Client.Manifest = table.clone(entries)
		end
		for i, entry in entries do
			local ds = entry._Local
			entry.Define = ds
			if ds then
				ds.Slot = firstSlot + i - 1
				ds.Mismatch, ds.Fits = entry._Mismatch == true, entry._Mismatch ~= true
			end
		end
	end
	F.Registry.PlayerRemoving = function(_rt, player)
		record("Registry.PlayerRemoving", player)
	end

	F.Stream.New = function()
		return stream()
	end
	F.Stream.Clear = function(s)
		record("Stream.Clear", s)
		s.Count = 0
		s.N = 0
		s.Head = 1
		table.clear(s.Member)
		table.clear(s._Records)
	end
	F.Stream.Pending = function(s)
		return s.N, s.Count - s.Head + 1
	end
	F.Stream.Filter = function(s)
		record("Stream.Filter", s)
		return 0
	end

	F.Budget.Init = function(_rt, session)
		record("Budget.Init", session)
	end
	F.Budget.Moved = function(_rt, session)
		record("Budget.Moved", session)
	end
	F.Hold.OnAck = function(_rt, session, ds)
		record("Hold.OnAck", session, ds)
	end
	F.Hold.ClientRelease = function(_rt, ds)
		record("Hold.ClientRelease", ds)
	end
	F.Hold.ClientRekeyed = function(_rt)
		record("Hold.ClientRekeyed")
	end
	F.Hold.PlayerRemoving = function(_rt, player)
		record("Hold.PlayerRemoving", player)
	end
	F.Hold.Rewind = function(_rt, session)
		record("Hold.Rewind", session)
	end
	F.Hold.CopiesChanged = function() end
	F.Hold.Watch = function(_rt, player)
		record("Hold.Watch", player)
	end
	F.Hold.Undrain = function(_rt, session)
		record("Hold.Undrain", session)
	end
	F.Hold.DropQueued = function(_rt, s)
		local _, records = F.Stream.Pending(s)
		F.Stream.Clear(s)
		return records
	end
	F.Hold.ReleaseDefine = function(_rt, player, ds, reason)
		record("Hold.ReleaseDefine", player, ds, reason)
		return 0
	end
	F.Flush.MarkDirty = function()
		record("Flush.MarkDirty")
	end
	F.Flush.Alive = function()
		return Fakes.FlushAlive
	end
	F.Flush.Start = function(rt)
		record("Flush.Start")
		-- Match Flush.Start by counting a new server frame for a new owner.
		rt.Heartbeats += 1
	end
	F.Flush.Now = function()
		record("Flush.Now")
	end
	F.Dispatch.Mark = function()
		return 7
	end
	F.Dispatch.Rollback = function(_rt, mark)
		record("Dispatch.Rollback", mark)
	end
	F.Dispatch.Run = function()
		record("Dispatch.Run")
	end
	F.Dispatch.PlayerRemoving = function(_rt, player)
		record("Dispatch.PlayerRemoving", player)
	end
	F.Dispatch.Unmetered = function()
		-- Outside dispatch there is no time to deduct from a sender's charge.
		return nil
	end
	F.Dispatch.Metered = function() end
	F.Datagram.ResetLatestRx = function(_rt, lane)
		record("Datagram.ResetLatestRx", lane)
	end
	F.Datagram.PlayerRemoving = function(_rt, player)
		record("Datagram.PlayerRemoving", player)
	end
	F.Datagram.ResetPlayerRx = function(_rt, player)
		record("Datagram.ResetPlayerRx", player)
	end
	F.Datagram.Clear = function(_rt, slots)
		table.clear(slots)
	end
	F.Datagram.DropDefine = function(_rt, _slots, ds, player)
		record("Datagram.DropDefine", ds, player)
		return 0
	end
	F.Rpc.Rekeyed = function(_rt, player)
		record("Rpc.Rekeyed", player)
	end
	F.Rpc.Revoked = function(_rt, ds, player)
		record("Rpc.Revoked", ds, player)
	end
	F.Rpc.PlayerRemoving = function(_rt, player)
		record("Rpc.PlayerRemoving", player)
	end
	F.Log.Emit = function(_rt, code, level, message)
		record("Log", code, level, message)
	end
	F.Log.Throttled = function(_rt, _key, code, level, message)
		record("Log", code, level, message)
	end
	F.Log.Once = function(_rt, _key, code, level, message)
		record("Log", code, level, message)
	end
	F.Log.OncePer = function(_rt, _key, code, level, message)
		record("Log", code, level, message)
	end
	F.Stats.Drop = function(_rt, ms, reason)
		record("Stats.Drop", ms, reason)
	end
	F.Stats.Sample = function(_rt, sampler, value)
		record("Stats.Sample", sampler, value)
	end
	F.Groups.PlayerRemoving = function(_rt, player)
		record("Groups.PlayerRemoving", player)
	end
	F.Values.PlayerRemoving = function(_rt, player)
		record("Values.PlayerRemoving", player)
	end
	F.Near.PlayerRemoving = function(_rt, player)
		record("Near.PlayerRemoving", player)
	end
	F.Reader.New = function()
		return {}
	end
	F.Reader.Reset = function(r, buf, start, limit, refs, refCount, direction)
		r.Buf, r.Limit, r.Refs, r.RefCount, r.RefCursor, r.Direction = buf, limit, refs, refCount, 0, direction
		return start
	end
end

-- Map each module path to its fake table.
local MOCKS = {
	{ "Security", "Frame" },
	{ "Security", "X25519" },
	{ "Security", "KeySchedule" },
	{ "Security", "Drbg" },
	{ "Security", "Select" },
	{ "Wire", "Handshake" },
	{ "Wire", "Ids" },
	{ "Wire", "Records" },
	{ "Schema", "Registry" },
	{ "Sched", "Stream" },
	{ "Sched", "Budget" },
	{ "Sched", "Hold" },
	{ "Sched", "Flush" },
	{ "Sched", "Dispatch" },
	{ "Sched", "Datagram" },
	{ "Rpc", "Rpc" },
	{ "Features", "Log" },
	{ "Features", "Stats" },
	{ "Features", "Groups" },
	{ "Features", "Values" },
	{ "Features", "Near" },
	{ "Codec", "Reader" },
	{ "Codec", "Refs" },
}

--- Installs the fakes before the spec requires any Signet module.
function Fakes.Mock(jest: any)
	for _, path in MOCKS do
		local folder, name = path[1], path[2]
		local fake = {}
		F[name] = fake
		jest.mock((Signet :: any)[folder][name], function()
			return fake
		end)
	end
	F.Refs.FakePlayers = setmetatable({}, { __mode = "k" })
	Fakes.HelloShape = jest.requireActual((Signet :: any).Wire.Handshake).HelloShape
	Fakes.Reset()
	-- Session and Gate access these modules through CryptoLink, so link the fakes there
	-- too.
	require(Signet.Core.CryptoLink).Load()
	return F
end

--- Restores the default behaviour and clears the call log before each test.
function Fakes.Reset()
	table.clear(Fakes.Calls)
	Fakes.JobSteps = 3
	Fakes.FlushAlive = true
	Fakes.OnParse = nil
	Fakes.Entries = {}
	Fakes.Bodies = {}
	Fakes.NextMac = nil
	Fakes.X25519Broken = false
	Fakes.Published = nil
	defaults()
end

function Fakes.Profile(byte: number): any
	return {
		Byte = byte,
		Mode = bit32.band(byte, 3),
		TagBytes = if bit32.band(byte, 8) ~= 0 then 8 else 4,
		SaltIds = bit32.band(byte, 16) ~= 0,
		Blake3 = bit32.band(byte, 32) ~= 0,
	}
end

local function deepCopy(t: any): any
	if type(t) ~= "table" then
		return t
	end
	local out = {}
	for k, v in t do
		out[k] = deepCopy(v)
	end
	return out
end

function Fakes.Config(): any
	return deepCopy(Defaults.Config)
end

local function security(): { [string]: number }
	local s = {}
	for _, key in Const.SecurityCounters do
		s[key] = 0
	end
	for _, lane in Const.Lanes do
		s["GateDrops." .. lane] = 0
		s["MacFailures." .. lane] = 0
	end
	for _, class in { "Structural", "Budget", "Value", "Race", "Policy" } do
		s["DecodeFailures." .. class] = 0
	end
	return s
end

function Fakes.Runtime(realm: "Server" | "Client", options: any?): any
	options = options or {}
	-- CpuStep sets the seconds per reading to model device speed under a time budget.
	local clock = { Now = 100, Cpu = 0, ServerTime = 1000, CpuStep = options.CpuStep or 0.0001 }
	local timers = {}
	local players = {}
	local fires = {}
	local handlers = {}
	local stamps = {}
	local rt
	local scheduler = {
		OnHeartbeat = function()
			return function() end
		end,
		Spawn = function(fnOrThread, ...)
			if type(fnOrThread) == "thread" then
				local ok, err = coroutine.resume(fnOrThread, ...)
				if not ok then
					error(err, 0)
				end
				return fnOrThread
			end
			local co = coroutine.create(fnOrThread)
			local ok, err = coroutine.resume(co, ...)
			if not ok then
				error(err, 0)
			end
			return co
		end,
		Defer = function(fnOrThread, ...)
			return rt.Scheduler.Spawn(fnOrThread, ...)
		end,
		Delay = function(seconds, fn, ...)
			local handle = { At = clock.Now + seconds, Fn = fn, Args = table.pack(...), Cancelled = false }
			table.insert(timers, handle)
			return handle
		end,
		Cancel = function(handle)
			handle.Cancelled = true
		end,
		Wait = function()
			return 0
		end,
	}
	local host = {
		IsStudio = options.Studio == true,
		IsRunning = true,
		IsLive = options.Live == true,
		GetPlayers = function()
			local list = {}
			for _, p in players do
				if p._Present then
					table.insert(list, p)
				end
			end
			return list
		end,
		OnPlayerAdded = function(callback)
			handlers.PlayerAdded = callback
			return function()
				handlers.PlayerAdded = nil
			end
		end,
		OnPlayerRemoving = function(callback)
			handlers.PlayerRemoving = callback
			return function()
				handlers.PlayerRemoving = nil
			end
		end,
		IsPlayer = function(v)
			return type(v) == "table" and v._Fake == true
		end,
		InPlayers = function(p)
			return type(p) == "table" and p._Present == true
		end,
		UserId = function(p)
			return p.UserId
		end,
		Name = function(p)
			return p.Name
		end,
		Ping = function()
			return 0.05
		end,
		RootPosition = function()
			return nil
		end,
		OwnsInstance = function()
			return false
		end,
		Kick = function(p, message)
			record("Host.Kick", p, message)
		end,
		LocalPlayer = nil,
		IsResimulating = function()
			return options.Resimulating == true
		end,
		BindToClose = function(callback)
			handlers.BindToClose = callback
		end,
		OwnerStamp = function(r, value)
			if value ~= nil then
				stamps[r] = value
			end
			return stamps[r]
		end,
		-- All fake runtimes share the published key. It stays nil until a server
		-- publishes one.
		ServerKey = function(value)
			if value ~= nil then
				record("Host.ServerKey", value)
				Fakes.Published = value
			end
			return Fakes.Published
		end,
	}
	local transport = {
		Realm = realm,
		FireClient = function(lane, player, frame)
			table.insert(fires, { Lane = lane, Player = player, Frame = frame })
		end,
		FireAllClients = function(lane, frame)
			table.insert(fires, { Lane = lane, Frame = frame })
		end,
		FireServer = function(lane, frame)
			table.insert(fires, { Lane = lane, Frame = frame })
		end,
		Connect = function(lane, handler)
			handlers[lane] = handler
			return function()
				handlers[lane] = nil
			end
		end,
		SelfCheck = function()
			return options.SelfCheck
		end,
		Release = function() end,
	}
	local profileByte = options.Mode or (Const.Mode.Integrity + Const.ProfileBits.SaltIds)
	rt = {
		Id = 1,
		Name = realm,
		Realm = realm,
		Default = options.Default == true,
		Transport = transport,
		Clock = {
			Now = function()
				return clock.Now
			end,
			ServerTime = function()
				return clock.ServerTime
			end,
			Cpu = function()
				-- Advance on every read so each budget runs out predictably.
				clock.Cpu += clock.CpuStep
				return clock.Cpu
			end,
		},
		Scheduler = scheduler,
		Entropy = {
			Seed = function()
				return buffer.create(64)
			end,
			Jitter = function()
				return buffer.create(8)
			end,
		},
		Host = host,
		Config = Fakes.Config(),
		Profile = Fakes.Profile(profileByte),
		Studio = options.Studio == true,
		EditMode = false,
		State = "Started",
		Frame = 0,
		Heartbeats = 0,
		FrameNow = 0,
		ServerTimeNow = 0,
		Defines = {},
		DefineList = {},
		DefinesByName = {},
		Members = {},
		Signals = {
			Ready = Signal.New(),
			HandshakeFailed = Signal.New(),
			Violation = Signal.New(),
			Backlog = Signal.New(),
			ResyncNeeded = Signal.New(),
			Rejected = Signal.New(),
			Quarantined = Signal.New(),
			Stopped = Signal.New(),
		},
		Stats = {
			Members = {},
			Security = security(),
			Lanes = {
				H = { FramesIn = 0, FramesOut = 0, BytesIn = 0, BytesOut = 0 },
				R = { FramesIn = 0, FramesOut = 0, BytesIn = 0, BytesOut = 0 },
				B = { FramesIn = 0, FramesOut = 0, BytesIn = 0, BytesOut = 0 },
				U = { FramesIn = 0, FramesOut = 0, BytesIn = 0, BytesOut = 0 },
				V = { FramesIn = 0, FramesOut = 0, BytesIn = 0, BytesOut = 0 },
			},
			Samples = {},
			Phase = table.create(#Const.PhaseCounts, 0),
		},
		Faces = {},
		Crypto = {
			Kernel = "Lazy",
			Ratio = 1,
			ChaCha = {},
			Blake2s = {},
			Drbg = {},
			Poly1305 = { Name = "Selected" },
			SelfTest = { Ok = true, Flags = options.SelfTestFlags or 0 },
			Blake3 = options.Blake3,
		},
		Debug = { Tap = nil },
		Tab = if realm == "Client" then require(Signet.Sched.Tab).New(false) else nil,
		_Clock = clock,
		_Timers = timers,
		_Players = players,
		_Fires = fires,
		_Handlers = handlers,
		_Stamps = stamps,
	}
	rt.Config.Server.Policy = options.Policy or "Quarantine"
	local PlayerState = require(Signet.Session.PlayerState)
	local GroupKey = require(Signet.Session.GroupKey)
	local Gate = require(Signet.Gate.Gate)
	local Violations = require(Signet.Gate.Violations)
	local Backlog = require(Signet.Gate.Backlog)
	local Lifecycle = require(Signet.Session.Lifecycle)
	PlayerState.Init(rt)
	if realm == "Server" then
		require(Signet.Session.Server).Init(rt)
	else
		require(Signet.Session.Client).Init(rt)
	end
	GroupKey.Init(rt)
	Gate.Init(rt)
	Violations.Init(rt)
	Backlog.Init(rt)
	Lifecycle.Init(rt)
	return rt
end

--- Adds a player that the host reports through GetPlayers and InPlayers.
function Fakes.Player(rt: any, userId: number?): any
	local id = userId or (#rt._Players + 1)
	local p = { _Fake = true, _Present = true, UserId = id, Name = "Player" .. id }
	table.insert(rt._Players, p)
	return p
end

--- Advances the clock and runs the Scheduler.Delay timers that fall due.
function Fakes.Advance(rt: any, seconds: number)
	rt._Clock.Now += seconds
	rt._Clock.ServerTime += seconds
	local due = {}
	for _, t in rt._Timers do
		if not t.Cancelled and not t.Fired and t.At <= rt._Clock.Now then
			table.insert(due, t)
		end
	end
	for _, t in due do
		t.Fired = true
		t.Fn(table.unpack(t.Args, 1, t.Args.n))
	end
end

--- Returns sends on one lane, optionally restricted to a single player.
function Fakes.Fires(rt: any, lane: string, player: any?): { any }
	local out = {}
	for _, f in rt._Fires do
		if f.Lane == lane and (player == nil or f.Player == player) then
			table.insert(out, f)
		end
	end
	return out
end

--- Builds a Hello with the supplied public key, nonce and flags. Capabilities go at
--- byte offset 3.
function Fakes.Hello(pub: buffer?, nonceByte: number?, flags: number?, caps: number?): buffer
	local b = buffer.create(Const.HelloLength)
	buffer.writeu8(b, 0, Const.Msg.Hello)
	buffer.writeu8(b, 1, 1)
	buffer.writeu8(b, 2, flags or 0)
	buffer.writeu8(b, 3, caps or 0)
	if pub then
		buffer.copy(b, 10, pub, 0, 32)
	end
	for i = 42, 49 do
		buffer.writeu8(b, i, nonceByte or 9)
	end
	return b
end

--- Builds just enough DefineState for manifests, acknowledgements, AmpMax and
--- RefAmpMax.
function Fakes.Define(name: string, amp: number?, refAmp: number?): any
	local codec = { Size = { Amp = amp or 1, RefAmp = refAmp or 0 } }
	return {
		Record = {
			Name = name,
			HashHex = "0123456789abcdef",
			Members = { { Payload = { C2S = codec }, Request = {}, Response = {} } },
		},
		Members = {},
		Acked = false,
		Mismatch = false,
		Live = false,
		LiveEpoch = 0,
		LiveBSeq = 0,
		LiveVSeq = 0,
	}
end

return Fakes
