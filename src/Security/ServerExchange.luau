--!strict
-- The server derives keys for a signed Welcome and handles a failed CONFIRM.

local Shapes = require(script.Parent.Parent.Core.Shapes)
local Const = require(script.Parent.Parent.Core.Const)
local Defaults = require(script.Parent.Parent.Core.Defaults)
local Version = require(script.Parent.Parent.Version)
local Nonce = require(script.Parent.Parent.Core.Nonce)
local Handshake = require(script.Parent.Parent.Wire.Handshake)
local Log = require(script.Parent.Parent.Features.Log)
local PlayerState = require(script.Parent.Parent.Session.PlayerState)
local Violations = require(script.Parent.Parent.Gate.Violations)
local Drbg = require(script.Parent.Drbg)
local KeySchedule = require(script.Parent.KeySchedule)
local X25519 = require(script.Parent.X25519)

type Runtime = Shapes.Runtime
type ServerSession = Shapes.ServerSession

local Caps = Defaults.Caps
local MODE_OFF = Const.Mode.Off
local REHELLO_CRYPTO = Const.Rehello.Crypto
local ZERO_KEY = string.rep("\0", 32)

local ServerExchange = {}

-- Link session callbacks after loading to avoid a require cycle.
local Server: any = nil
local hooks: any = nil
function ServerExchange.Link(server: any, linked: any): ()
	Server = server
	hooks = linked
end

function ServerExchange.CryptoUnavailableText(rt: Runtime): string
	local selfTest = rt.Crypto.SelfTest
	return `{Const.Prefix}the crypto self-test failed on this server (flags {selfTest.Flags}, X25519 field `
		.. `{if selfTest.Field == false then "failed" else "ok"}): every handshake that needs it is refused (Reject `
		.. `"Crypto") for the lifetime of this server; frames are never sent unsigned or under a weaker key`
end

function ServerExchange.CryptoUnavailable(rt: Runtime): ()
	Log.Once(rt, `CRYPTO_UNAVAILABLE|{rt.Id}`, "CRYPTO_UNAVAILABLE", "Error", ServerExchange.CryptoUnavailableText(rt))
end

--- Refuses signing if the MAC or stream cipher fails its self-test. ServerRandom can
--- proceed without a working X25519 implementation.
function ServerExchange.CannotSeal(rt: Runtime, hello: buffer): boolean
	local selfTest = rt.Crypto.SelfTest
	if
		selfTest == nil
		or not (selfTest.Ok == false or (selfTest.Field == false and buffer.readstring(hello, 10, 32) ~= ZERO_KEY))
	then
		return false
	end
	ServerExchange.CryptoUnavailable(rt)
	return true
end

--- Derives session keys and the Welcome signing key. Off mode can load crypto for
--- tickets but still uses zero master and manifest keys and a plain Welcome.
function ServerExchange.Keys(
	rt: Runtime,
	session: ServerSession,
	shared: buffer,
	serverPub: buffer
): (buffer, Shapes.SessionKeys, buffer?)
	local kernels = rt.Crypto
	-- The keyed hash mixes in peer bytes while preserving the generator's seed entropy.
	local peer = (session.ClientPubKey :: string) .. buffer.tostring(rt.Entropy.Jitter())
	Drbg.Reseed(kernels.Drbg, buffer.fromstring(peer))
	local serverNonce = Nonce.Bytes(rt, 16)
	local profile = rt.Profile
	if profile.Mode == MODE_OFF then
		return serverNonce, KeySchedule.Session(kernels, buffer.create(32)), nil
	end
	local transcript = KeySchedule.Transcript(
		Version.Protocol,
		Handshake.ProfileByte(profile),
		rt.Host.UserId(session.Player),
		session.ClientPub :: buffer,
		serverPub,
		session.ClientNonce :: buffer,
		serverNonce
	)
	local master = KeySchedule.Master(kernels, shared, transcript)
	local keys = KeySchedule.Session(kernels, master, profile.PlainS2C)
	return serverNonce, keys, keys.S2C_H -- manifest key derived in Registry.ManifestEntries
end

function ServerExchange.Advance(rt: Runtime, state: any, session: ServerSession, deadline: number): boolean
	local pub = session.ClientPub :: buffer
	if buffer.readstring(pub, 0, 32) == ZERO_KEY then
		-- ServerRandom puts the same random bytes in the shared secret and public key
		-- slot.
		local random = Nonce.Bytes(rt, 32)
		hooks.Complete(rt, session, random, random)
		return true
	end
	local job = session.Job
	if job == nil then
		job = X25519.NewJob(state.Secret :: buffer, pub, rt.Crypto.Kernel)
		session.Job = job
	end
	if not X25519.Step(job :: Shapes.X25519Job, deadline, rt.Clock.Steps or rt.Clock.Cpu) then
		return false
	end
	hooks.Count(rt, "X25519Ops")
	session.Job = nil
	local shared = (job :: Shapes.X25519Job).Result
	if shared == nil or buffer.readstring(shared, 0, 32) == ZERO_KEY then
		-- A missing or all-zero shared secret cannot establish the session.
		hooks.State(rt, session, "Connecting")
		session.ClientPubKey = nil
		local private: any = session
		private._Refused = "BadKey"
		hooks.Wake(rt) -- HelloDeadline applies again in Connecting
		Violations.Strike(rt, session.Player, "BadKey")
		return true
	end
	hooks.Complete(rt, session, shared, state.Public :: buffer)
	return true
end

--- Publishes the static public key so clients can start the exchange while Hello is in
--- flight. Generation shares the ladder budget with session exchanges.
function ServerExchange.StaticKeyReady(rt: Runtime, state: any, deadline: number): boolean
	local selfTest = rt.Crypto.SelfTest
	if selfTest ~= nil and (selfTest.Ok == false or selfTest.Field == false) then
		-- A failed self-test prevents publication. No key generation remains to wait
		-- for.
		return true
	end
	local job = state.KeyJob
	if job == nil then
		local secret = X25519.SecretFromSeed(Nonce.Bytes(rt, 32))
		state.Secret = secret
		job = X25519.NewJob(secret, nil, rt.Crypto.Kernel)
		state.KeyJob = job
	end
	if not X25519.Step(job :: Shapes.X25519Job, deadline, rt.Clock.Steps or rt.Clock.Cpu) then
		return false
	end
	hooks.Count(rt, "X25519Ops")
	local public = (job :: Shapes.X25519Job).Result
	state.Public = public
	state.KeyJob = nil
	local publish = rt.Host.ServerKey
	if public ~= nil and publish ~= nil then
		pcall(publish, public)
	end
	return public ~= nil
end

--- Allows a limited number of retries without strikes because a failed first CONFIRM
--- can indicate a client crypto fault. Refuses the handshake after that limit.
function ServerExchange.ConfirmMacFailed(rt: Runtime, session: ServerSession): ()
	local private: any = session
	if session.State ~= "Await" or private._CryptoFailed then
		return
	end
	local ps = PlayerState.Get(rt, session.Player)
	if ps == nil then
		return
	end
	local psPrivate: any = ps
	local failures = (psPrivate._ConfirmMacFail or 0) + 1
	psPrivate._ConfirmMacFail = failures
	local capLeft = rt.Studio or ps.Rekeys < Caps.ClientRekeysPerPlayer
	if failures <= Caps.CryptoRehellosPerPlayer and capLeft then
		-- Recovery skips cooldown but still consumes a rekey to bound repeated
		-- exchanges.
		hooks.State(rt, session, "Keyx")
		private._CryptoRekey = true
		Server.Rehello(rt, session, REHELLO_CRYPTO)
		psPrivate._ChargeRehello = true
	else
		private._CryptoFailed = true
		hooks.Report(rt, ps, session.Player, "Confirm")
	end
end

return ServerExchange
