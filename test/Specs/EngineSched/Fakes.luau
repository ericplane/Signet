--!nonstrict
-- Hand-built runtimes and fake collaborators isolate the scheduler from the rest of the
-- engine.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Signet = ReplicatedStorage.Packages.Signet

local Const = require(Signet.Core.Const)
local Defaults = require(Signet.Core.Defaults)
local Signal = require(Signet.Core.Signal)

local M = {
	Writer = require(Signet.Codec.Writer),
	Ids = require(Signet.Wire.Ids),
	Frag = require(Signet.Wire.Frag),
	Records = require(Signet.Wire.Records),
	-- The scheduler seals through this table, which links to Security/Frame.
	Frame = require(Signet.Core.CryptoLink).Frame,
	Bucket = require(Signet.Gate.Bucket),
	Bank = require(Signet.Gate.Bank),
	Backlog = require(Signet.Gate.Backlog),
	Violations = require(Signet.Gate.Violations),
	Stats = require(Signet.Features.Stats),
	Log = require(Signet.Features.Log),
	Use = require(Signet.Features.Use),
	Values = require(Signet.Features.Values),
	Groups = require(Signet.Features.Groups),
	Lifecycle = require(Signet.Session.Lifecycle),
	Server = require(Signet.Session.Server),
	Client = require(Signet.Session.Client),
	GroupKey = require(Signet.Session.GroupKey),
	PlayerState = require(Signet.Session.PlayerState),
	Registry = require(Signet.Schema.Registry),
}

local Sched = {
	Stream = require(Signet.Sched.Stream),
	Budget = require(Signet.Sched.Budget),
	Datagram = require(Signet.Sched.Datagram),
	Dispatch = require(Signet.Sched.Dispatch),
	Hold = require(Signet.Sched.Hold),
	Fanout = require(Signet.Sched.Fanout),
	Flush = require(Signet.Sched.Flush),
	Tab = require(Signet.Sched.Tab),
	Wake = require(Signet.Sched.Wake),
	Rpc = require(Signet.Rpc.Rpc),
	Idempotency = require(Signet.Rpc.Idempotency),
}

local Fakes = {}
Fakes.Modules = M
Fakes.Sched = Sched
Fakes.Const = Const
Fakes.Defaults = Defaults

local function writeVar(b, c, n)
	while n >= 0x80 do
		buffer.writeu8(b, c, n % 0x80 + 0x80)
		n = n // 0x80
		c += 1
	end
	buffer.writeu8(b, c, n)
	return c + 1
end

local function readVar(b, c)
	local n, scale = 0, 1
	while true do
		local byte = buffer.readu8(b, c)
		c += 1
		if byte < 0x80 then
			return n + byte * scale, c
		end
		n += (byte - 0x80) * scale
		scale *= 0x80
	end
end
Fakes.ReadVar = readVar
Fakes.WriteVar = writeVar

--- Returns a buffer sized to the bytes the callback writes, such as a byte for w.u8(1)
--- followed by a varint for w.var(300).
function Fakes.Bytes(build)
	-- Server frames can reach 64 KB. Allow room for the header as well as a body that
	-- size.
	local b = buffer.create(131072)
	local c = 0
	local w = {}
	function w.u8(v)
		buffer.writeu8(b, c, v)
		c += 1
	end
	function w.u16(v)
		buffer.writeu16(b, c, v)
		c += 2
	end
	function w.u32(v)
		buffer.writeu32(b, c, v)
		c += 4
	end
	function w.var(v)
		c = writeVar(b, c, v)
	end
	function w.raw(src, off, len)
		buffer.copy(b, c, src, off or 0, len or buffer.len(src))
		c += len or buffer.len(src)
	end
	build(w)
	local out = buffer.create(c)
	buffer.copy(out, 0, b, 0, c)
	return out
end

--- Formats the requested bytes as a hex string such as "01 02 ff".
function Fakes.Hex(b, off, len)
	local parts = {}
	for i = off or 0, (off or 0) + (len or buffer.len(b)) - 1 do
		table.insert(parts, string.format("%02x", buffer.readu8(b, i)))
	end
	return table.concat(parts, " ")
end

--- Calls Stream.AppendB with the supplied plan fields. Returns the status, body length,
--- header length and destination stream.
function Fakes.AppendB(s, codec, wireId, room, prio, member, frame, ...)
	local function now()
		return frame
	end
	local plan = {
		Codec = codec,
		Prio = prio,
		Member = member,
		Runtime = { Frame = frame, Clock = { Now = now } },
		BWire = wireId,
		BHead = room,
	}
	local status, bodyLen, target = Sched.Stream.AppendB(s, plan, ...)
	return status, bodyLen, plan.BHead, target
end

function Fakes.Salt(shift)
	return { Identity = false, Keys = { shift or 5, 0, 0, 0 }, Enc = {}, Dec = {} }
end

function Fakes.Identity()
	return { Identity = true, Keys = { 0, 0, 0, 0 }, Enc = {}, Dec = {} }
end

local function saltEncode(t, g)
	if t.Identity then
		return g
	end
	local shift = t.Keys[1]
	if g < 128 then
		return (g - 1 + shift) % 127 + 1
	end
	return (g - 128 + shift) % 16256 + 128
end

local function saltDecode(t, w)
	if t.Identity then
		return w
	end
	local shift = t.Keys[1]
	if w < 128 then
		return (w - 1 - shift) % 127 + 1
	end
	return (w - 128 - shift) % 16256 + 128
end
Fakes.SaltEncode = saltEncode
Fakes.SaltDecode = saltDecode

local function newStream(cap)
	cap = cap or 256
	return {
		Buf = buffer.create(cap),
		Cap = cap,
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
		GenericLeft = 262144,
		Heap = 0,
		Hwm = 0,
		HwmAt = 0,
	}
end
Fakes.NewStream = newStream

-- Writer.Grow must leave the stream alone when the encoder holds a different buffer.
-- Grow that buffer privately.
local function grow(s, need, used, held)
	local cap = s.Cap
	while cap < need do
		cap *= 2
	end
	local b = buffer.create(cap)
	if held ~= nil and held ~= s.Buf then
		buffer.copy(b, 0, held, 0, used)
		return b
	end
	buffer.copy(b, 0, s.Buf, 0, used)
	s.Buf = b
	s.Cap = cap
	return b
end

local function bucketRefill(b, now)
	if now > b.Last then
		b.Tokens = math.min(b.Cap, b.Tokens + (now - b.Last) * b.Rate)
		b.Last = now
	end
end

-- AppendRaw commits a complete record to the stream.
local function appendBytes(s, bytes, refs, refN)
	Sched.Stream.AppendRaw(s, bytes, 0, buffer.len(bytes), refs, refN or 0, 0, nil, 0)
end

-- Benchmarks can disable call logging to avoid measuring the fake.
Fakes.Calls = {}
-- The fake seal returns the bare payload, so keep its epoch byte separately.
Fakes.SealedEpoch = setmetatable({}, { __mode = "k" }) :: { [buffer]: number }
Fakes.Logging = true
local function log(name, ...)
	table.insert(Fakes.Calls, { Name = name, Args = table.pack(...) })
end

function Fakes.Called(name)
	local list = {}
	for _, call in Fakes.Calls do
		if call.Name == name then
			table.insert(list, call.Args)
		end
	end
	return list
end

-- Fakes.Set overrides a collaborator for one test.
local overrides = {}
function Fakes.Set(name, fn)
	overrides[name] = fn
end

-- Patch collaborators directly so Jest's mock restoration cannot remove suite-wide
-- fakes.
local patched = {}
local function fake(_jest, module, moduleName, fnName, impl)
	if patched[module] == nil then
		patched[module] = {}
	end
	if patched[module][fnName] == nil then
		patched[module][fnName] = { Original = module[fnName] }
	end
	local key = moduleName .. "." .. fnName
	module[fnName] = function(...)
		if Fakes.Logging then
			log(key, ...)
		end
		local override = overrides[key]
		if override then
			return override(...)
		end
		return impl(...)
	end
end

--- Installs the suite hooks and resets the fakes before each test.
function Fakes.Hooks(JestGlobals)
	JestGlobals.beforeAll(function()
		Fakes.Install()
	end)
	JestGlobals.afterAll(function()
		Fakes.Uninstall()
	end)
	JestGlobals.beforeEach(function()
		Fakes.Reset()
	end)
end

--- Clears the call log and overrides before each test.
function Fakes.Reset()
	table.clear(Fakes.Calls)
	table.clear(overrides)
end

function Fakes.Uninstall()
	for module, fns in patched do
		for fnName, entry in fns do
			module[fnName] = entry.Original
		end
	end
	table.clear(patched)
end

function Fakes.Install(jest)
	Fakes.Reset()
	local function nothing() end

	fake(jest, M.Writer, "Writer", "NewStream", newStream)
	fake(jest, M.Writer, "Writer", "Grow", grow)
	fake(jest, M.Ids, "Ids", "Encode", saltEncode)
	fake(jest, M.Ids, "Ids", "Decode", saltDecode)
	fake(jest, M.Frag, "Frag", "WriteRecord", function(s, flags, total, chunk, off, len, refN)
		appendBytes(
			s,
			Fakes.Bytes(function(w)
				w.u8(0)
				w.u8(Const.Ctrl.Frag)
				if refN > 0 then
					w.u8(flags + Const.FragFlags.Refs)
					w.u8(refN)
				else
					w.u8(flags)
				end
				if total ~= nil then
					w.var(total)
				end
				w.var(len)
				w.raw(chunk, off, len)
			end)
		)
	end)
	-- Each B lane chunk uses wire id 0 around the 04 control, flags, optional total,
	-- length and chunk bytes. Only the last chunk carries refs.
	fake(jest, M.Frag, "Frag", "Split", function(dst, src, k, room, broadcast)
		local start = if k == 1 then 0 else src.Ends[k - 1]
		local stop = src.Ends[k]
		local from = math.max(src.HeadOff, start)
		local remaining = stop - from
		local chunk = math.min(remaining, room - 12)
		if chunk < remaining and chunk < 64 then
			return 0
		end
		local first = from == start
		local last = chunk == remaining
		local flags = (if first then Const.FragFlags.First else 0) + (if last then Const.FragFlags.Last else 0)
		local body = Fakes.Bytes(function(w)
			w.u8(Const.Ctrl.Frag)
			w.u8(flags)
			if first then
				w.var(stop - start)
			end
			w.var(chunk)
			w.raw(src.Buf, from, chunk)
		end)
		local refs, refN = nil, 0
		if last then
			local r0 = if k == 1 then 0 else src.RefEnds[k - 1]
			refN = src.RefEnds[k] - r0
			refs = table.move(src.Refs, r0 + 1, r0 + refN, 1, {})
		end
		local bytes = Fakes.Bytes(function(w)
			w.u8(0)
			if broadcast then
				w.var(2 * buffer.len(body))
			end
			w.raw(body)
		end)
		appendBytes(dst, bytes, refs, refN)
		src.HeadOff = from + chunk
		return buffer.len(bytes)
	end)
	fake(jest, M.Frag, "Frag", "Expired", function()
		return false
	end)
	fake(jest, M.Records, "Records", "WriteRpcRes", function(s, corr, body, len, refs, refN)
		appendBytes(
			s,
			Fakes.Bytes(function(w)
				w.u8(0)
				w.u8(Const.Ctrl.RpcRes)
				w.var(corr)
				w.var(len * 2 + (if refN > 0 then 1 else 0))
				if refN > 0 then
					w.u8(refN)
				end
				if body and len > 0 then
					w.raw(body, 0, len)
				end
			end),
			refs,
			refN
		)
	end)
	fake(jest, M.Records, "Records", "WriteRpcErr", function(s, corr, status, body, len)
		appendBytes(
			s,
			Fakes.Bytes(function(w)
				w.u8(0)
				w.u8(Const.Ctrl.RpcErr)
				w.var(corr)
				w.u8(status)
				w.var(len)
				if body and len > 0 then
					w.raw(body, 0, len)
				end
			end)
		)
	end)
	fake(jest, M.Records, "Records", "WriteRpcCancel", function(s, corr)
		appendBytes(
			s,
			Fakes.Bytes(function(w)
				w.u8(0)
				w.u8(Const.Ctrl.RpcCancel)
				w.var(corr)
			end)
		)
	end)
	fake(jest, M.Records, "Records", "WriteRekey", function(s, epoch, key32, bStart, vStart)
		appendBytes(
			s,
			Fakes.Bytes(function(w)
				w.u8(0)
				w.u8(Const.Ctrl.Rekey)
				w.u8(epoch)
				w.raw(key32, 0, 32)
				w.u32(bStart)
				w.u32(vStart)
			end)
		)
	end)
	fake(jest, M.Records, "Records", "WriteLive", function(s, slot, epoch, bSeq, vSeq)
		appendBytes(
			s,
			Fakes.Bytes(function(w)
				w.u8(0)
				w.u8(Const.Ctrl.Live)
				w.var(slot)
				w.u8(epoch)
				w.u32(bSeq)
				w.u32(vSeq)
			end)
		)
	end)
	fake(jest, M.Records, "Records", "WriteRehello", function(s, reason)
		appendBytes(
			s,
			Fakes.Bytes(function(w)
				w.u8(0)
				w.u8(Const.Ctrl.Rehello)
				w.u8(reason)
			end)
		)
	end)
	-- The wire id and lenRefs are varints. An odd lenRefs adds a one-byte ref count
	-- before the body.
	fake(jest, M.Records, "Records", "BroadcastWrap", function(dst, src, k, wireId)
		local start = if k == 1 then 0 else src.Ends[k - 1]
		local _, c = readVar(src.Buf, start)
		local bodyLen = src.Ends[k] - c
		local r0 = if k == 1 then 0 else src.RefEnds[k - 1]
		local refN = src.RefEnds[k] - r0
		local refs = table.move(src.Refs, r0 + 1, r0 + refN, 1, {})
		appendBytes(
			dst,
			Fakes.Bytes(function(w)
				w.var(wireId)
				w.var(bodyLen * 2 + (if refN > 0 then 1 else 0))
				if refN > 0 then
					w.u8(refN)
				end
				w.raw(src.Buf, c, bodyLen)
			end),
			refs,
			refN
		)
	end)
	-- Advance the sequence number even though the fake seal returns the payload
	-- unchanged.
	fake(jest, M.Frame, "Frame", "Seal", function(_kernels, tx, _profile, _dgram, _prefix, epoch, src, off, len)
		tx.Seq += 1
		local out = buffer.create(len)
		buffer.copy(out, 0, src, off, len)
		Fakes.SealedEpoch[out] = epoch
		return out
	end)
	fake(jest, M.Bucket, "Bucket", "New", function(rate, cap, now, factor, floor)
		return {
			Tokens = cap,
			Last = now,
			Rate = rate * (factor or 1),
			Cap = cap,
			Floor = floor or 0,
			Credit = 0,
			CreditUntil = 0,
			Spilled = 0,
		}
	end)
	fake(jest, M.Bucket, "Bucket", "Take", function(b, cost, now)
		bucketRefill(b, now)
		if b.Tokens >= cost then
			b.Tokens -= cost
			return true
		end
		return false
	end)
	fake(jest, M.Bucket, "Bucket", "Available", function(b, now)
		bucketRefill(b, now)
		return b.Tokens
	end)
	fake(jest, M.Bucket, "Bucket", "Debit", function(b, cost, now)
		bucketRefill(b, now)
		b.Tokens = math.max(b.Floor, b.Tokens - cost)
	end)
	fake(jest, M.Bucket, "Bucket", "Refund", function(b, cost)
		b.Tokens = math.min(b.Cap, b.Tokens + cost)
	end)
	fake(jest, M.Bucket, "Bucket", "Credit", nothing)
	fake(jest, M.Bucket, "Bucket", "SetRate", function(b, rate, cap, now)
		bucketRefill(b, now)
		b.Rate = rate
		b.Cap = cap
		b.Tokens = math.min(b.Tokens, cap)
	end)
	fake(jest, M.Backlog, "Backlog", "DrainAll", nothing)
	fake(jest, M.Violations, "Violations", "Strike", function()
		return false
	end)
	fake(jest, M.Violations, "Violations", "Pump", nothing)
	fake(jest, M.Stats, "Stats", "Drop", function(rt, ms, reason, player)
		if ms ~= nil then
			local field = Const.DropField[reason]
			-- Stats counts a reason without a matching field only in the per-reason
			-- totals.
			if field ~= nil then
				ms.Stats.Dropped[field] = (ms.Stats.Dropped[field] or 0) + 1
			end
			ms.Stats._Reasons = ms.Stats._Reasons or {}
			ms.Stats._Reasons[reason] = (ms.Stats._Reasons[reason] or 0) + 1
			if player ~= nil then
				M.Stats.DropCopy(rt, ms, reason, player)
			end
		end
	end)
	fake(jest, M.Stats, "Stats", "Sample", nothing)
	fake(jest, M.Stats, "Stats", "Count", nothing)
	fake(jest, M.Log, "Log", "Emit", nothing)
	fake(jest, M.Log, "Log", "Throttled", nothing)
	fake(jest, M.Log, "Log", "Once", nothing)
	fake(jest, M.Use, "Use", "Active", function()
		return false
	end)
	fake(jest, M.Use, "Use", "Inbound", function()
		return true
	end)
	fake(jest, M.Use, "Use", "Outbound", function()
		return true
	end)
	fake(jest, M.Values, "Values", "AnyDirty", function()
		return false
	end)
	fake(jest, M.Values, "Values", "DirtyFor", function(rt)
		return M.Values.AnyDirty(rt)
	end)
	fake(jest, M.Values, "Values", "Collect", function()
		return 0, {}
	end)
	fake(jest, M.Values, "Values", "Direct", function()
		-- Force the general path for assembling frames.
		return false
	end)
	fake(jest, M.Values, "Values", "MarkPlayer", nothing)
	fake(jest, M.Values, "Values", "Apply", nothing)
	fake(jest, M.Values, "Values", "Sent", nothing)
	fake(jest, M.Values, "Values", "Wrote", nothing)
	fake(jest, M.Values, "Values", "Encoded", function()
		return { Buf = buffer.create(0), N = 0 }
	end)
	fake(jest, M.Groups, "Groups", "IsGroup", function(v)
		return type(v) == "table" and v.__Group == true
	end)
	fake(jest, M.Groups, "Groups", "Members", function(g)
		return g.List
	end)
	fake(jest, M.Lifecycle, "Lifecycle", "AssertNetwork", function()
		return nil
	end)
	fake(jest, M.Lifecycle, "Lifecycle", "IsResimulating", function()
		return false
	end)
	fake(jest, M.Server, "Server", "Ensure", function(rt, player)
		return rt.Sessions[player]
	end)
	fake(jest, M.Server, "Server", "OnDrained", function(_rt, session)
		session.ReadyFired = true
	end)
	fake(jest, M.Server, "Server", "Timers", nothing)
	fake(jest, M.Server, "Server", "RunJobs", nothing)
	fake(jest, M.Server, "Server", "Rehello", nothing)
	fake(jest, M.Client, "Client", "Step", nothing)
	fake(jest, M.GroupKey, "GroupKey", "Current", function(rt)
		return rt._Group
	end)
	fake(jest, M.GroupKey, "GroupKey", "Tx", function(rt, lane)
		return rt._Group.Tx[lane]
	end)
	fake(jest, M.GroupKey, "GroupKey", "BroadcastIds", function(rt)
		return rt._Group.Ids
	end)
	fake(jest, M.GroupKey, "GroupKey", "MaybeRotate", function()
		return false
	end)
	fake(jest, M.PlayerState, "PlayerState", "Charge", function(_rt, ps, bytes)
		ps.Memory += bytes
		return true
	end)
	fake(jest, M.PlayerState, "PlayerState", "Release", function(_rt, ps, bytes)
		ps.Memory -= bytes
	end)
	fake(jest, M.Registry, "Registry", "Visible", function()
		return true
	end)
	fake(jest, M.Registry, "Registry", "Lookup", function(rt, dir, global)
		return rt._Lookup[dir][global]
	end)
end

local function zeroTable()
	return setmetatable({}, {
		__index = function()
			return 0
		end,
	})
end

local function deepCopy(t)
	if type(t) ~= "table" then
		return t
	end
	local out = {}
	for k, v in t do
		out[k] = deepCopy(v)
	end
	return out
end

--- Builds a runtime with optional Studio checks. Mode defaults to Integrity and can be
--- set to Off.
function Fakes.Runtime(realm, opts)
	opts = opts or {}
	local clock = { T = 100 }
	local sched = { Deferred = {}, Errors = {}, Delayed = {} }
	local transport = { Fired = {} }
	function transport.FireClient(lane, player, frame, ...)
		table.insert(
			transport.Fired,
			{ Lane = lane, Player = player, Frame = frame, Refs = table.pack(...), All = false }
		)
	end
	function transport.FireAllClients(lane, frame, ...)
		table.insert(transport.Fired, { Lane = lane, Frame = frame, Refs = table.pack(...), All = true })
	end
	function transport.FireServer(lane, frame, ...)
		table.insert(transport.Fired, { Lane = lane, Frame = frame, Refs = table.pack(...) })
	end
	function transport.Connect()
		return function() end
	end
	local heartbeats = {}
	local scheduler = {
		OnHeartbeat = function(cb)
			table.insert(heartbeats, cb)
			return function()
				local i = table.find(heartbeats, cb)
				if i then
					table.remove(heartbeats, i)
				end
			end
		end,
		Spawn = function(f, ...)
			local co = if type(f) == "function" then coroutine.create(f) else f
			local ok, err = coroutine.resume(co, ...)
			if not ok then
				table.insert(sched.Errors, err)
			end
			return co
		end,
		Defer = function(f, ...)
			local co = if type(f) == "function" then coroutine.create(f) else f
			table.insert(sched.Deferred, { co, table.pack(...) })
			return co
		end,
		Delay = function(s, f, ...)
			local entry = { At = clock.T + s, Fn = f, Args = table.pack(...) }
			table.insert(sched.Delayed, entry)
			return entry
		end,
		Cancel = function(handle)
			if type(handle) == "thread" then
				pcall(coroutine.close, handle)
			end
		end,
		Wait = function()
			return 0
		end,
	}
	local modeName = opts.Mode or "Integrity"
	local mode = Const.Mode[modeName]
	local config = deepCopy(Defaults.Config)
	config.Profile.Mode = modeName
	config.Client.KeyExchange = "Auto"
	local stats = { Members = {}, Security = zeroTable(), Lanes = {}, Samples = {} }
	for _, lane in Const.Lanes do
		stats.Lanes[lane] = { FramesIn = 0, FramesOut = 0, BytesIn = 0, BytesOut = 0 }
	end
	local rt = {
		Id = 1,
		Name = realm,
		Realm = realm,
		Default = false,
		Transport = transport,
		Clock = {
			Now = function()
				return clock.T
			end,
			ServerTime = function()
				return clock.T + 1000
			end,
			Cpu = os.clock,
		},
		Scheduler = scheduler,
		Entropy = {},
		Host = {
			IsStudio = opts.Studio == true,
			IsRunning = true,
			IsLive = false,
			IsPlayer = function(v)
				return type(v) == "table" and v.__Player == true
			end,
			UserId = function(p)
				return p.UserId
			end,
			Ping = function()
				return opts.Ping or 0.05
			end,
		},
		Config = config,
		Profile = {
			Byte = 0,
			Mode = mode,
			TagBytes = 4,
			SaltIds = true,
			Blake3 = false,
		},
		Studio = opts.Studio == true,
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
		Stats = stats,
		Faces = {},
		PlayerStates = {},
		Sessions = {},
		Client = nil,
		Tab = if realm == "Client" then Sched.Tab.New(false) else nil,
		Debug = { Tap = nil },
		Crypto = {},
		_Clock = clock,
		_Sched = sched,
		_Heartbeats = heartbeats,
		_Lookup = { C2S = {}, S2C = {} },
		_Group = {
			Epoch = 1,
			G = buffer.create(32),
			Ids = Fakes.Salt(11),
			Tx = { B = { Seq = 0, LaneId = 4 }, V = { Seq = 0, LaneId = 5 } },
		},
	}
	-- The server Heartbeat reads PendingN directly, so it must agree with the fake
	-- Values.AnyDirty.
	rt.Values = setmetatable({}, {
		__index = function(_, key)
			if key == "PendingN" then
				return if M.Values.AnyDirty(rt) then 1 else 0
			end
			return nil
		end,
	})
	Sched.Dispatch.Init(rt)
	Sched.Hold.Init(rt)
	Sched.Flush.Init(rt)
	Sched.Rpc.Init(rt)
	return rt
end

--- Runs deferred threads, including the parked flush thread, until the queue is empty.
function Fakes.RunDeferred(rt)
	local queue = rt._Sched.Deferred
	while #queue > 0 do
		local entry = table.remove(queue, 1)
		local ok, err = coroutine.resume(entry[1], table.unpack(entry[2], 1, entry[2].n))
		if not ok then
			table.insert(rt._Sched.Errors, err)
		end
	end
end

function Fakes.Advance(rt, seconds)
	rt._Clock.T += seconds
end

--- Advances the client by dt seconds and runs the Heartbeat handler before the deferred
--- flush. Flush errors reach the caller. The next Heartbeat checks all queues, so sends
--- in between wait for it without calling Wake.Rise.
function Fakes.ClientBeat(rt, dt)
	local S, queue = rt.Sched, rt._Sched.Deferred
	if S.Conn == nil then
		Sched.Flush.Start(rt)
	end
	Fakes.Advance(rt, dt)
	for _, handler in table.clone(rt._Heartbeats) do
		handler(dt)
	end
	for k, entry in queue do
		if entry[1] == S.Thread then
			table.remove(queue, k)
			S.Scheduled = false
			local ok, err = pcall(Sched.Flush.Heartbeat, rt, entry[2][1])
			if not ok then
				-- Match the flush thread's recovery after an error.
				Sched.Wake.At(rt, -math.huge)
				error(err, 0)
			end
			break
		end
	end
	rt.Tab[Sched.Tab.Slots.EARLY], rt.Tab[Sched.Tab.Slots.NOTEEND] = 0, 0
end

--- Simulates Fire on a member whose fast path is ready. Only the tab marks the new
--- record.
function Fakes.Press(rt, ms, ...)
	local S, T, slots = rt.Sched, rt.Tab, Sched.Tab.Slots
	local dirty, calm = S.Dirty, T[slots.CALMFRAME]
	Sched.Fanout.Fire(rt, ms, nil, ...)
	S.Dirty, T[slots.CALMFRAME], T[slots.NEW] = dirty, calm, true
end

function Fakes.Codec(kind, maxSize)
	local codec = { Path = "Test", Direction = "S2C", Tuple = false, Arity = 1, HeapCharge = 8, Private = {} }
	local function need(s, b, c, n)
		if c + n > s.Cap then
			return M.Writer.Grow(s, c + n, c)
		end
		return b
	end
	if kind == "u8" then
		codec.Size = { MinSize = 1, MaxSize = 1, Fixed = 1, MinElemBits = 8, Refs = 0, MaxRetained = 0, Amp = 0 }
		codec.Encode = function(s, b, c, v)
			if type(v) ~= "number" or v < 0 or v > 255 or v % 1 ~= 0 then
				return b, c, Const.Status.Range
			end
			b = need(s, b, c, 1)
			buffer.writeu8(b, c, v)
			return b, c + 1, nil
		end
		codec.Decode = function(r, c, out, at)
			if c + 1 > r.Limit then
				return Const.Status.Truncated, c
			end
			if not r.Skip then
				out[at] = buffer.readu8(r.Buf, c)
			end
			return 0, c + 1
		end
		codec.Explain = function(v)
			return "data: expected integer 0..255 (t.U8), got " .. tostring(v)
		end
		codec.ExplainNoValue = function()
			return "data: expected integer 0..255 (t.U8)"
		end
	elseif kind == "bytes" then
		local max = maxSize or 4096
		codec.Size = { MinSize = 2, MaxSize = 2 + max, MinElemBits = 16, Refs = 0, MaxRetained = 0, Amp = 0 }
		codec.Encode = function(s, b, c, v)
			if type(v) ~= "string" or #v > max then
				return b, c, Const.Status.String
			end
			b = need(s, b, c, 2 + #v)
			buffer.writeu16(b, c, #v)
			buffer.writestring(b, c + 2, v)
			return b, c + 2 + #v, nil
		end
		codec.Decode = function(r, c, out, at)
			if c + 2 > r.Limit then
				return Const.Status.Truncated, c
			end
			local n = buffer.readu16(r.Buf, c)
			if c + 2 + n > r.Limit then
				return Const.Status.Truncated, c
			end
			if not r.Skip then
				out[at] = buffer.readstring(r.Buf, c + 2, n)
			end
			return 0, c + 2 + n
		end
		codec.Explain = function(v)
			return "data: expected string (t.String), got " .. typeof(v)
		end
		codec.ExplainNoValue = function()
			return "data: expected string (t.String)"
		end
	elseif kind == "ref" then
		codec.Size = { MinSize = 1, MaxSize = 1, MinElemBits = 8, Refs = 1, MaxRetained = 0, Amp = 0 }
		codec.Encode = function(s, b, c, v)
			b = need(s, b, c, 1)
			buffer.writeu8(b, c, v.V)
			s.RefN += 1
			s.Refs[s.RefN] = v.Ref
			return b, c + 1, nil
		end
		codec.Decode = function(r, c, out, at)
			if c + 1 > r.Limit then
				return Const.Status.Truncated, c
			end
			r.RefCursor += 1
			if not r.Skip then
				out[at] = { V = buffer.readu8(r.Buf, c), Ref = r.Refs[r.RefCursor] }
			end
			return 0, c + 1
		end
		codec.Explain = function()
			return nil
		end
		codec.ExplainNoValue = codec.Explain
	elseif kind == "tuple2" then
		codec.Tuple = true
		codec.Arity = 2
		codec.Size = { MinSize = 2, MaxSize = 2, Fixed = 2, MinElemBits = 16, Refs = 0, MaxRetained = 0, Amp = 0 }
		codec.Encode = function(s, b, c, x, y)
			b = need(s, b, c, 2)
			buffer.writeu8(b, c, x)
			buffer.writeu8(b, c + 1, y)
			return b, c + 2, nil
		end
		codec.Decode = function(r, c, out, at)
			if not r.Skip then
				out[at] = buffer.readu8(r.Buf, c)
				out[at + 1] = buffer.readu8(r.Buf, c + 1)
			end
			return 0, c + 2
		end
		codec.Explain = function()
			return nil
		end
		codec.ExplainNoValue = codec.Explain
	elseif kind == "none" then
		codec.Arity = 0
		codec.Size = { MinSize = 0, MaxSize = 0, Fixed = 0, MinElemBits = 8, Refs = 0, MaxRetained = 0, Amp = 0 }
		codec.Encode = function(_s, b, c)
			return b, c, nil
		end
		codec.Decode = function(_r, c)
			return 0, c
		end
		codec.Explain = function()
			return nil
		end
		codec.ExplainNoValue = codec.Explain
	elseif kind == "throws" then
		codec.Size = { MinSize = 1, MaxSize = 1, MinElemBits = 8, Refs = 0, MaxRetained = 0, Amp = 0 }
		codec.Encode = function(_s, b, c, v)
			return b, c + v.missing.field, nil
		end
		codec.Decode = function(_r, c)
			return 0, c
		end
		codec.Explain = function()
			return "data: expected table (t.Struct), got nil"
		end
		codec.ExplainNoValue = function()
			return "data: expected table (t.Struct)"
		end
	else
		error("unknown fake codec " .. tostring(kind))
	end
	return codec
end

local defineCounter = 0
function Fakes.Define(rt, opts)
	opts = opts or {}
	defineCounter += 1
	local record = {
		Name = opts.Name or ("Def" .. defineCounter),
		HashHex = opts.HashHex or "0123456789abcdef",
		Lazy = opts.Lazy == true,
		Members = {},
	}
	local ds = {
		Record = record,
		Runtime = rt,
		Members = {},
		C2SHotBase = 0,
		C2SColdBase = 0,
		S2CHotBase = 0,
		S2CColdBase = 0,
		Slot = nil,
		Acked = opts.Acked ~= false,
		Mismatch = opts.Mismatch == true,
		Live = true,
		LiveEpoch = 0,
		LiveBSeq = 0,
		LiveVSeq = 0,
	}
	rt.Defines[record] = ds
	table.insert(rt.DefineList, ds)
	return ds
end

function Fakes.Member(rt, opts)
	opts = opts or {}
	local ds = opts.Define or Fakes.Define(rt)
	local name = opts.Name or "Event"
	local codec = opts.Codec or Fakes.Codec("u8")
	local kind = opts.Kind or "ToClient"
	local delivery = opts.Delivery or "Reliable"
	local priority = opts.Priority or "Normal"
	local record = {
		Define = ds.Record,
		Name = name,
		Path = name,
		FullName = ds.Record.Name .. "." .. name,
		Kind = kind,
		Tuple = opts.Tuple or codec.Tuple,
		Arity = codec.Arity,
		C2S = true,
		S2C = true,
		Options = {
			Delivery = delivery,
			LatestKey = opts.LatestKey,
			Priority = priority,
			RateLimit = opts.RateLimit,
			Cost = opts.Cost or 1,
			QueueBeforeReady = if opts.QueueBeforeReady == nil then priority ~= "Low" else opts.QueueBeforeReady,
			Hot = false,
			Broadcast = opts.Broadcast or "Auto",
			Chunk = opts.Chunk == true,
			OnInvalid = opts.OnInvalid,
			AllowUnknown = false,
			AllowCustom = false,
			Timeout = opts.Timeout or 10,
			InFlight = opts.InFlight or 4,
			Idempotent = opts.Idempotent == true,
			CancelOnTimeout = opts.CancelOnTimeout == true,
		},
		Payload = { C2S = codec, S2C = codec },
		Request = { C2S = opts.Request or codec, S2C = opts.Request or codec },
		Response = { C2S = opts.Response or codec, S2C = opts.Response or codec },
		Label = "Signet:on:" .. name,
	}
	local ms = {
		Record = record,
		Define = ds,
		Runtime = rt,
		FullName = record.FullName,
		GlobalC2S = opts.GlobalC2S,
		GlobalS2C = opts.GlobalS2C,
		Listeners = {},
		Guards = {},
		Subscribed = false,
		Yielded = false,
		Waiters = {},
		Stats = {
			Sent = 0,
			Received = 0,
			BytesOut = 0,
			BytesIn = 0,
			Dropped = {},
			Rpc = {},
			Why = {},
			WhyHead = 0,
			FireAllFrames = 0,
		},
		Warned = {},
	}
	rt.Members[record] = ms
	table.insert(ds.Members, ms)
	if opts.GlobalC2S then
		rt._Lookup.C2S[opts.GlobalC2S] = ms
	end
	if opts.GlobalS2C then
		rt._Lookup.S2C[opts.GlobalS2C] = ms
	end
	return ms
end

local playerCounter = 0
function Fakes.Player(userId)
	playerCounter += 1
	local id = userId or playerCounter
	return { __Player = true, UserId = id, Name = "Player" .. id }
end

function Fakes.PlayerState(rt, player)
	local ps = {
		Player = player,
		UserId = player.UserId,
		PerMember = {},
		SustainedOver = {},
		LastRAt = 0,
		ScoreHigh = 0,
		ScoreLow = 0,
		LowAt = 0,
		LowAccrual = {},
		Strikes = {},
		Quarantined = false,
		Folds = {},
		RpcInFlight = 0,
		RpcPerMember = {},
		RpcIn = {},
		Zombies = 0,
		Idempotency = {},
		IdemBytes = 0,
		IdemCount = 0,
		SuspendedListeners = 0,
		PreListenerCount = 0,
		IterCount = 0,
		Holds = {},
		HoldBytes = 0,
		StartupDropped = 0,
		Uncharged = 0,
		UnchargedAt = -math.huge,
		Inbound = { Entries = {}, Head = 1, Count = 0, Bytes = 0 },
		InboundLost = 0,
		LastRehelloAt = 0,
		Rekeys = 0,
		LastNewKeyAt = 0,
		ExpectRehello = false,
		BudgetOverride = nil,
		Memory = 0,
		BytesIn = 0,
		BytesOut = 0,
		MeterAt = 0,
		MeterIn = 0,
		MeterOut = 0,
	}
	M.Bank.Set(ps, M.Bank.Slots.EVENTS, M.Bucket.New(600, 1200, rt._Clock.T))
	rt.PlayerStates[player] = ps
	return ps
end

--- Creates an established server session with startup drained by default. Salt shifts
--- the ids, which otherwise stay unchanged.
function Fakes.Session(rt, player, opts)
	opts = opts or {}
	local ps = rt.PlayerStates[player] or Fakes.PlayerState(rt, player)
	local ids = if opts.Salt then Fakes.Salt(opts.Salt) else Fakes.Identity()
	local session = {
		Player = player,
		State = opts.State or "Est",
		Generation = 1,
		CreatedAt = 0,
		Keys = {},
		TxR = { Seq = 0, LaneId = 1 },
		TxU = { Seq = 0, LaneId = 2 },
		IdsC2S = ids,
		IdsS2C = ids,
		Manifest = {},
		SlotOf = {},
		ManifestCtr = 0,
		Acks = {},
		NotRequired = {},
		RevokedAt = {},
		DrainComplete = if opts.DrainComplete == nil then true else opts.DrainComplete,
		Lossy = false,
		LossyUntil = 0,
		AmpMax = 0,
		RefAmpMax = 0,
		EstAt = opts.EstAt or 0,
		ReadyFired = if opts.DrainComplete == false then false else true,
		Ctrl = Sched.Stream.New(),
		Rel = Sched.Stream.New(),
		Bulk = Sched.Stream.New(),
		Dgram = Sched.Stream.New(),
		Latest = {},
		BacklogBytes = 0,
		RpcOut = {},
		NextCorr = 0,
		FragRest = 0,
	}
	Sched.Budget.Init(rt, session)
	rt.Sessions[player] = session
	return session, ps
end

--- Records the session's acknowledgement of this define at the given slot with status
--- 0.
function Fakes.Ack(session, ds, slot)
	slot = slot or (#session.Manifest + 1)
	session.Manifest[slot] = ds
	session.SlotOf[ds] = slot
	session.Acks[slot] = 0
	return slot
end

--- Creates a keyed client session with optional Salt. State defaults to Ready.
function Fakes.ClientSession(rt, opts)
	opts = opts or {}
	local ids = if opts.Salt then Fakes.Salt(opts.Salt) else Fakes.Identity()
	local cs = {
		State = opts.State or "Ready",
		StartedAt = 0,
		Attempt = 0,
		NextHelloAt = 0,
		WelcomeFailures = 0,
		TxR = { Seq = 0, LaneId = 1 },
		TxU = { Seq = 0, LaneId = 2 },
		IdsC2S = ids,
		IdsS2C = ids,
		Manifest = {},
		Limits = deepCopy(Defaults.Config.Server.Limits),
		Ctrl = Sched.Stream.New(),
		Rel = Sched.Stream.New(),
		Dgram = Sched.Stream.New(),
		Latest = {},
		Startup = Sched.Stream.New(),
		Hold = Sched.Stream.New(),
		WantFlush = false,
		RpcOut = {},
		NextCorr = 0,
		HandshakeSeconds = 0,
		Rekeyed = false,
		Mirror = nil,
	}
	rt.Client = cs
	return cs
end

--- Expands each BATCH into records. Unicast omits body lengths, so supply a length for
--- each wire id.
function Fakes.Records(b, lengths)
	local out = {}
	local c = 0
	local n = buffer.len(b)
	while c < n do
		local id
		id, c = readVar(b, c)
		if id == 0 then
			local typ = buffer.readu8(b, c)
			c += 1
			local rec = { Id = 0, Type = typ, At = c }
			if typ == Const.Ctrl.RpcRes or typ == Const.Ctrl.RpcErr then
				rec.Corr, c = readVar(b, c)
				local len
				if typ == Const.Ctrl.RpcErr then
					rec.Status = buffer.readu8(b, c)
					len, c = readVar(b, c + 1)
				else
					rec.Status = Const.Rpc.Ok
					local lenRefs
					lenRefs, c = readVar(b, c)
					len = lenRefs // 2
					if lenRefs % 2 == 1 then
						rec.RefCount = buffer.readu8(b, c)
						c += 1
					end
				end
				rec.Len = len
				rec.Body = buffer.readstring(b, c, len)
				c += len
			elseif typ == Const.Ctrl.RpcCancel then
				rec.Corr, c = readVar(b, c)
			elseif typ == Const.Ctrl.Rekey then
				rec.Epoch = buffer.readu8(b, c)
				rec.BStart = buffer.readu32(b, c + 33)
				rec.VStart = buffer.readu32(b, c + 37)
				c += 41
			elseif typ == Const.Ctrl.Live then
				rec.Slot, c = readVar(b, c)
				rec.Epoch = buffer.readu8(b, c)
				rec.BSeq = buffer.readu32(b, c + 1)
				c += 9
			elseif typ == Const.Ctrl.Frag then
				rec.Flags = buffer.readu8(b, c)
				c += 1
				if bit32.band(rec.Flags, Const.FragFlags.Refs) ~= 0 then
					rec.RefCount = buffer.readu8(b, c)
					c += 1
				end
				if bit32.band(rec.Flags, Const.FragFlags.First) ~= 0 then
					rec.Total, c = readVar(b, c)
				end
				local len
				len, c = readVar(b, c)
				rec.Len = len
				c += len
			elseif typ == Const.Ctrl.Rehello then
				rec.Reason = buffer.readu8(b, c)
				c += 1
			elseif typ == Const.Ctrl.Batch then
				-- The id and count apply to every body in the batch.
				local batchId
				batchId, c = readVar(b, c)
				local count = buffer.readu8(b, c)
				c += 1
				for _ = 1, count do
					local len = lengths[batchId]
					assert(len ~= nil, "Fakes.Records: no length for wire id " .. batchId)
					if type(len) == "function" then
						len = len(b, c)
					end
					table.insert(out, { Id = batchId, Body = buffer.readstring(b, c, len), Batch = true })
					c += len
				end
				continue
			else
				error("Fakes.Records: unknown control type " .. typ)
			end
			table.insert(out, rec)
		else
			local len = lengths[id]
			assert(len ~= nil, "Fakes.Records: no length for wire id " .. id)
			if type(len) == "function" then
				len = len(b, c)
			end
			table.insert(out, { Id = id, Body = buffer.readstring(b, c, len) })
			c += len
		end
	end
	return out
end

--- Returns the transport calls made on one lane.
function Fakes.Fired(rt, lane)
	local list = {}
	for _, call in rt.Transport.Fired do
		if lane == nil or call.Lane == lane then
			table.insert(list, call)
		end
	end
	return list
end

return Fakes
