--!strict
-- The client negotiates a key exchange, verifies Welcome and recovers signed frames
-- after key or sequence failures.

local Shapes = require(script.Parent.Parent.Core.Shapes)
local Const = require(script.Parent.Parent.Core.Const)
local Defaults = require(script.Parent.Parent.Core.Defaults)
local Version = require(script.Parent.Parent.Version)
local CryptoLink = require(script.Parent.Parent.Core.CryptoLink)
local Handshake = require(script.Parent.Parent.Wire.Handshake)

local modules = CryptoLink.Load()
local Frame = CryptoLink.Frame
local Drbg = modules.Drbg
local KeySchedule = modules.KeySchedule
local X25519 = modules.X25519
local Select = modules.Select

type Runtime = Shapes.Runtime
type ClientSession = Shapes.ClientSession

local Caps = Defaults.Caps
local MODE_OFF = Const.Mode.Off
local FRAME = Const.Frame
local FLAGS = Const.SelfTestFlags
-- If self-tests rule out X25519 or frame signing, send a zero key.
local SERVER_RANDOM_FLAGS = FLAGS.NoMac + FLAGS.X25519Failed + FLAGS.ArxFailed
local GAP_WINDOWS = 4 -- extra seq8 windows for gaps over 127 frames
local RESYNC_FRAMES = Caps.ResyncFrames
local LOST_KEY = Caps.LostKeySeconds
local LADDER_STEPS = 255 -- Montgomery ladder steps per scalar multiplication
local SYNC_STEP = 0.001 / 16
local HEARTBEAT = 1 / 60 -- seconds per Heartbeat at the default 60 Hz
local SLOW_FRAME = 0.25 -- maximum frame time in seconds for sizing a join slice

local Exchange = {}

local client: any = nil

function Exchange.Link(hooks: any): ()
	client = hooks
end

local function count(rt: Runtime, key: string)
	local security = rt.Stats.Security
	security[key] = (security[key] or 0) + 1
end

function Exchange.Flags(rt: Runtime, p: any): number
	local crypto: any = rt.Crypto
	local result = if crypto ~= nil then crypto.SelfTest else nil
	local flags = if result ~= nil and type(result.Flags) == "number" then result.Flags else 0
	return bit32.bor(flags, p.ExtraFlags)
end

-- Only install a MAC variant after the caller accepts it. A frame retry requires
-- verification. A failed CONFIRM leaves Rehello no frame to check.
local function tryNextMac(rt: Runtime, p: any, verify: (kernels: any) -> boolean): boolean
	local crypto: any = rt.Crypto
	local trial = table.clone(crypto)
	local nextMac = Select.NextMac(trial)
	while nextMac ~= nil do
		trial.Poly1305 = nextMac
		if verify(trial) then
			crypto.Poly1305 = nextMac
			p.ExtraFlags = bit32.bor(p.ExtraFlags, FLAGS.MacFallback)
			count(rt, "MacKernelSwitch")
			return true
		end
		nextMac = Select.NextMac(trial)
	end
	return false
end

-- A joining client can spend longer on each exchange slice than a client rekeying
-- during play.
local function keygenSlice(rt: Runtime, p: any, dt: number): number
	local isLoaded = rt.Host.IsLoaded
	if p.Readies == 0 or (isLoaded ~= nil and not isLoaded()) then
		return math.max(Caps.ClientKeygenSliceLoading, math.min(dt, SLOW_FRAME) / 3)
	end
	return Caps.ClientKeygenSliceDesktop
end

-- Only a failure needs the full X25519 known-answer test.
local function x25519Broken(rt: Runtime): boolean
	local options: any = { FullX25519 = true, Cpu = rt.Clock.Cpu }
	local ok, result = pcall(Select.SelfTest, Select.Kernels(rt.Crypto.Kernel), options)
	return ok and result.X25519 == false
end

--- Starts the exchange while Hello is in flight. The result applies only if Welcome
--- carries the same public key.
function Exchange.PreExchange(rt: Runtime, cs: ClientSession, p: any): ()
	local read = rt.Host.ServerKey
	local secret = cs.Secret
	if p.PreJob ~= nil or read == nil or secret == nil or p.ServerRandom then
		return
	end
	local ok, pub = pcall(read, nil)
	if ok and type(pub) == "buffer" and buffer.len(pub) == 32 and X25519.IsCanonical(pub, 0) then
		p.PrePub = pub
		p.PreJob = X25519.NewJob(secret, pub, rt.Crypto.Kernel)
	end
end

--- Selects ServerRandom if the device cannot run X25519 or seal frames.
function Exchange.Choose(rt: Runtime, p: any): ()
	local configured = rt.Config.Client.KeyExchange
	if configured == "ServerRandom" or bit32.band(Exchange.Flags(rt, p), SERVER_RANDOM_FLAGS) ~= 0 then
		p.ServerRandom = true
		p.Decided = true
	elseif configured == "X25519" then
		p.Decided = true
	end
end

local function keygenDone(rt: Runtime, cs: ClientSession, p: any, job: Shapes.X25519Job)
	cs.KeygenJob = nil
	local pub = job.Result
	if pub == nil or X25519.AllZero(pub) or not X25519.IsCanonical(pub, 0) then
		-- A working ladder with a clamped scalar produces a nonzero canonical public
		-- key. Fall back to ServerRandom if the ladder fails.
		pub = nil
		p.ServerRandom = true
		p.ExtraFlags = bit32.bor(p.ExtraFlags, FLAGS.X25519Failed)
		cs.Secret = nil
	end
	cs.Pub = pub
	client.SendHello(rt)
end

--- Starts a key series. ServerRandom can send Hello immediately. X25519 needs the
--- client's public key first.
function Exchange.KeySeries(rt: Runtime, cs: ClientSession, p: any): ()
	local drbg = rt.Crypto.Drbg
	cs.Nonce = Drbg.Bytes(drbg, 8)
	if p.ServerRandom then
		cs.Secret = nil
		cs.Pub = nil
		cs.KeygenJob = nil
		client.SendHello(rt)
		return
	end
	local secret = X25519.SecretFromSeed(Drbg.Bytes(drbg, 32))
	cs.Secret = secret
	cs.Pub = nil
	cs.State = "Init"
	local job = X25519.NewJob(secret, nil, rt.Crypto.Kernel)
	cs.KeygenJob = job
	local cpu = rt.Clock.Cpu
	-- Even a deadline in the past allows one ladder step.
	local t0 = cpu()
	local done = X25519.Step(job, -math.huge, cpu)
	local step = cpu() - t0
	p.KeygenSeconds = step
	if not p.Decided then
		p.Decided = true
		if rt.Config.Client.KeyExchange == "Auto" and step * LADDER_STEPS > Caps.ServerRandomKeygenProjection then
			-- Use ServerRandom to bound the join delay on slow devices.
			p.ServerRandom = true
			cs.KeygenJob = nil
			cs.Secret = nil
			client.SendHello(rt)
			return
		end
	end
	if not done and step <= SYNC_STEP then
		local t1 = cpu()
		done = X25519.Step(job, math.huge, cpu)
		p.KeygenSeconds += cpu() - t1
	end
	if done then
		keygenDone(rt, cs, p, job)
	end
end

function Exchange.Welcome(rt: Runtime, cs: ClientSession, p: any, header: Handshake.WelcomeHeader): ()
	if not p.ServerRandom and not X25519.IsCanonical(header.ServerPub, 0) then
		-- Reject a noncanonical server key without raising.
		client.Failed(rt)
		return
	end
	cs.State = "Deriving"
	-- Keep the result for Welcome retries within this key series.
	local pre = p.PreJob
	if pre ~= nil and buffer.tostring(p.PrePub :: buffer) ~= buffer.tostring(header.ServerPub) then
		-- A different public key in Welcome requires a fresh exchange.
		pre = nil
	end
	if p.ServerRandom then
		client.Finish(rt, header, header.ServerPub)
	elseif pre ~= nil and (pre.Done or p.KeygenSeconds <= Caps.ClientExchangeSyncMaxKeygen) then
		X25519.Step(pre, math.huge, rt.Clock.Cpu)
		client.Finish(rt, header, pre.Result)
	elseif pre ~= nil then
		cs.ExchangeJob = pre
		p.Pending = header
	elseif p.KeygenSeconds <= Caps.ClientExchangeSyncMaxKeygen then
		local ok, shared = pcall(X25519.Shared, cs.Secret :: buffer, header.ServerPub, rt.Crypto.Kernel)
		client.Finish(rt, header, if ok then shared else nil)
	else
		cs.ExchangeJob = X25519.NewJob(cs.Secret :: buffer, header.ServerPub, rt.Crypto.Kernel)
		p.Pending = header
	end
end

function Exchange.Slice(rt: Runtime, cs: ClientSession, p: any, state: string, dt: number): ()
	local cpu = rt.Clock.Cpu
	local slice = keygenSlice(rt, p, dt)
	if state == "Init" then
		local job = cs.KeygenJob :: Shapes.X25519Job
		local t0 = cpu()
		local done = X25519.Step(job, t0 + slice, cpu)
		p.KeygenSeconds += cpu() - t0
		if done then
			keygenDone(rt, cs, p, job)
		end
	elseif state == "Hello" then
		X25519.Step(p.PreJob :: Shapes.X25519Job, cpu() + slice, cpu)
	else
		local job = cs.ExchangeJob :: Shapes.X25519Job
		local header = p.Pending
		if X25519.Step(job, cpu() + slice, cpu) then
			cs.ExchangeJob = nil
			client.Finish(rt, header, job.Result)
		end
	end
end

--- Verifies the negotiated profile when opening Welcome because the key transcript
--- includes the profile byte.
function Exchange.Open(rt: Runtime, cs: ClientSession, p: any, header: any, shared: buffer): (any, any, buffer, boolean)
	local kernels = rt.Crypto
	local off = header.Profile.Mode == MODE_OFF
	local master: buffer
	if off then
		master = buffer.create(32)
	else
		local transcript = KeySchedule.Transcript(
			Version.Protocol,
			header.Profile.Byte,
			rt.Host.UserId(rt.Host.LocalPlayer),
			cs.Pub or buffer.create(32),
			header.ServerPub,
			cs.Nonce :: buffer,
			header.ServerNonce
		)
		master = KeySchedule.Master(kernels, shared, transcript)
	end
	local keys = KeySchedule.Session(kernels, master, header.Profile.PlainS2C)
	local keyH = if off then nil else keys.S2C_H
	local bodyBytes = Handshake.OpenWelcomeBody(kernels, header, keyH)
	if bodyBytes == nil and not off and not p.MacRetried then
		-- Try another MAC variant once per key before checking X25519.
		p.MacRetried = true
		local opened: buffer? = nil
		local switched = tryNextMac(rt, p, function(trial: any): boolean
			opened = Handshake.OpenWelcomeBody(trial, header, keyH)
			return opened ~= nil
		end)
		if switched then
			bodyBytes = opened
			p.MacSwitched = true
		elseif not p.ServerRandom and x25519Broken(rt) then
			p.ServerRandom = true
			p.ExtraFlags = bit32.bor(p.ExtraFlags, FLAGS.X25519Failed)
			return keys, nil, master, true
		end
	end
	local body = if bodyBytes ~= nil then Handshake.ReadWelcomeBody(bodyBytes) else nil
	if body == nil or off then
		return keys, body, buffer.create(32), false
	end
	return keys, body, KeySchedule.Manifest(kernels, master, body.ManifestCtr), false
end

--- Keeps transmit keys in Frame and leaves decoys in exposed client state.
function Exchange.Hide(rt: Runtime, cs: ClientSession, keys: Shapes.SessionKeys): ()
	local kernels = rt.Crypto
	local decoyR, decoyU = Frame.Decoy(kernels, keys.C2S_R), Frame.Decoy(kernels, keys.C2S_U)
	Frame.Hide(cs.TxR :: any, decoyR)
	Frame.Hide(cs.TxU :: any, decoyU)
	keys.C2S_R, keys.C2S_U = decoyR, decoyU
end

--- Retries without advancing replay state on failure. Gaps over 127 ordered frames can
--- need later seq8 windows. Each candidate must exceed Last and pass its own MAC check.
--- Skip this search once for a duplicate from the initial broadcast drain.
function Exchange.Reopen(rt: Runtime, p: any, rx: any, fp: any, lane: string, f: buffer, status: number, seq: number)
	local dgram = lane == "U" or lane == "V"
	local prefix = if (lane == "B" or lane == "V") and rt.Profile.Mode ~= MODE_OFF then 1 else 0
	local opened, off, len = status, 0, 0
	if status == FRAME.Ok then
		opened = FRAME.Mac
		local now = rt.Clock.Now()
		local payloadLen = buffer.len(f) - Frame.Overhead(fp, dgram, prefix)
		if fp.Mode ~= MODE_OFF and now - p.CanaryAt >= 1 and not Frame.UsesBlake3(fp, prefix, payloadLen) then
			p.CanaryAt = now
			tryNextMac(rt, p, function(trial: any): boolean
				opened, off, len = Frame.Open(trial, rx, fp, dgram, prefix, f, seq)
				return opened == FRAME.Ok
			end)
		end
	end
	if opened ~= FRAME.Ok and not dgram and status ~= FRAME.Short then
		if lane == "B" and status == FRAME.Replay and rx.Skip == rx.Last then
			rx.Skip = nil
			return opened, off, len, seq
		end
		for k = 1, GAP_WINDOWS do
			local checked, at = Frame.Check(rx, fp, false, prefix, f, 256 * k)
			if checked ~= FRAME.Ok then
				break
			end
			local result, start, length = Frame.Open(rt.Crypto, rx, fp, false, prefix, f, at)
			if result == FRAME.Ok then
				return result, start, length, at
			end
		end
		return FRAME.Mac, 0, 0, 0
	end
	return opened, off, len, seq
end

--- Requests resync after repeated failures on a reliable lane because the gap may
--- exceed every search window. Startup drain duplicates do not count.
function Exchange.Unopened(rt: Runtime, cs: ClientSession, p: any, streak: any, laneId: number, rx: Shapes.RxState): ()
	if streak.Rx ~= rx or streak.Last ~= rx.Last then
		streak.Rx = rx
		streak.Last = rx.Last
		streak.Count = 0
	end
	streak.Count += 1
	if streak.Count >= RESYNC_FRAMES then
		client.Resync(rt, cs, p, laneId)
	end
end

--- Waits because a broadcast datagram can overtake its group key. If the same epoch
--- stays unknown and the current receive window makes no progress for LostKeySeconds,
--- request resync.
function Exchange.NoKey(rt: Runtime, cs: ClientSession, p: any, epoch: number, current: Shapes.RxState): ()
	local lost = p.LostKey
	local now = rt.Clock.Now()
	if lost.Epoch ~= epoch or lost.Rx ~= current or lost.Last ~= current.Highest then
		lost.Epoch = epoch
		lost.Rx = current
		lost.Last = current.Highest
		lost.Since = now
	elseif now - lost.Since >= LOST_KEY then
		client.Resync(rt, cs, p, Const.LaneId.B)
	end
end

--- Tries another MAC variant and checks X25519 before a charged rekey. A failed CONFIRM
--- gives REHELLO reason 4 and leaves no frame to verify the new variant against.
function Exchange.Rehello(rt: Runtime, p: any): ()
	tryNextMac(rt, p, function()
		return true
	end)
	if not p.ServerRandom and x25519Broken(rt) then
		p.ServerRandom = true
		p.ExtraFlags = bit32.bor(p.ExtraFlags, FLAGS.X25519Failed)
	end
end

--- Times a disposable ladder before sending Hello early. Slices help only when the
--- estimated round trip covers their work.
function Exchange.EarlyHello(rt: Runtime, kind: ("Lazy" | "Bor")?): boolean
	local cpu = rt.Clock.Cpu
	local job = X25519.NewJob(X25519.SecretFromSeed(buffer.create(32)), nil, kind or "Lazy")
	X25519.Step(job, -math.huge, cpu)
	-- Use the fastest warm step so preemption cannot inflate the estimate.
	local step = math.huge
	for _ = 1, 3 do
		local t0 = cpu()
		X25519.Step(job, -math.huge, cpu)
		step = math.min(step, cpu() - t0)
	end
	if step > SYNC_STEP then
		return false
	end
	local keygen = step * LADDER_STEPS
	if keygen <= Caps.ClientExchangeSyncMaxKeygen then
		return true
	end
	local ok, rtt = pcall(rt.Host.Ping, nil)
	return ok and type(rtt) == "number" and rtt >= math.ceil(keygen / Caps.ClientKeygenSliceLoading) * HEARTBEAT
end

return Exchange
