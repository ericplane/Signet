--!nonstrict
-- Check the order of the server handshake, including repeated Hello messages and
-- acknowledgements that apply only once.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local describe, it, expect, jest, beforeEach =
	JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.jest, JestGlobals.beforeEach

local Fakes = require(script.Parent.Fakes)
local F = Fakes.Mock(jest)

local Signet = ReplicatedStorage.Packages.Signet
local Server = require(Signet.Session.Server)
local Lifecycle = require(Signet.Session.Lifecycle)
local Const = require(Signet.Core.Const)
local Defaults = require(Signet.Core.Defaults)

local Caps = Defaults.Caps
local rt, player, ps, keyCounter

local function newPub(): buffer
	keyCounter += 1
	return Fakes.PubOf(Fakes.Key(keyCounter))
end

local function rejects(): { number }
	local out = {}
	for _, f in Fakes.Fires(rt, "H", player) do
		if buffer.readu8(f.Frame, 0) == Const.Msg.Reject then
			table.insert(out, buffer.readu8(f.Frame, 1))
		end
	end
	return out
end

local function welcomes(): { buffer }
	local out = {}
	for _, f in Fakes.Fires(rt, "H", player) do
		if buffer.readu8(f.Frame, 0) == Const.Msg.Welcome then
			table.insert(out, f.Frame)
		end
	end
	return out
end

-- Accept Hello and run the handshake job until the session reaches Await.
local function toAwait(pub: buffer?): any
	Server.OnHello(rt, player, Fakes.Hello(pub or newPub()))
	Server.RunJobs(rt, 1)
	return rt.Sessions[player]
end

local function nonceOf(session: any): buffer
	local n = buffer.create(8)
	buffer.copy(n, 0, session.ServerNonce, 0, 8)
	return n
end

beforeEach(function()
	Fakes.Reset()
	keyCounter = 0
	rt = Fakes.Runtime("Server")
	player = Fakes.Player(rt, 21)
	ps = nil
end)

describe("Ensure (ensureSession)", function()
	it("creates one session and PlayerState per present player, idempotently", function()
		local s1 = Server.Ensure(rt, player)
		local s2 = Server.Ensure(rt, player)
		expect(s1).toBe(s2)
		expect(s1.State).toBe("Connecting")
		expect(rt.PlayerStates[player]).never.toBe(nil)
		expect(Fakes.Count("Budget.Init")).toBe(1)
		expect(s1.HelloDeadline).toBe(rt.Clock.Now() + rt.Config.Server.HelloTimeout)
	end)

	it("refuses players not in Players and tombstoned players (no resurrection)", function()
		local gone = Fakes.Player(rt, 22)
		gone._Present = false
		expect(Server.Ensure(rt, gone)).toBe(nil)
		Lifecycle.Tombstone(rt, player)
		expect(Server.Ensure(rt, player)).toBe(nil)
		Server.OnHello(rt, player, Fakes.Hello(newPub()))
		expect(rt.Sessions[player]).toBe(nil)
	end)

	it("keeps rt.Sched.ActivePlayers at the number of sessions", function()
		rt.Sched = { ActivePlayers = 0 }
		local other = Fakes.Player(rt, 23)
		Server.Ensure(rt, player)
		Server.Ensure(rt, player)
		Server.Ensure(rt, other)
		expect(rt.Sched.ActivePlayers).toBe(2)
		Server.Close(rt, other)
		Server.Close(rt, other)
		expect(rt.Sched.ActivePlayers).toBe(1)
	end)

	it("drops the flush's seal-time loading answer whenever a session starts loading", function()
		rt.Sched = { ActivePlayers = 0, Loading = false }
		local session = Server.Ensure(rt, player) :: any
		expect(rt.Sched.Loading).toBeNil()
		rt.Sched.Loading = false
		Server.OnHello(rt, player, Fakes.Hello(newPub()))
		expect(session.State).toBe("Keyx")
		expect(rt.Sched.Loading).toBeNil()
		session.State = "Quarantined"
		rt.Sched.Loading = false
		Server.Unquarantine(rt, session)
		expect(session.State).never.toBe("Quarantined")
		expect(rt.Sched.Loading).toBeNil()
		rt.Sched.Loading = false
		Server.Quarantine(rt, session)
		expect(rt.Sched.Loading).toBe(false)
	end)

	it("every change of who takes broadcast copies drops the flush's list of them", function()
		local changes = 0
		F.Hold.CopiesChanged = function()
			changes += 1
		end
		local function changed(): boolean
			local was = changes
			changes = 0
			return was > 0
		end
		local session = Server.Ensure(rt, player)
		expect(changed()).toBe(true)
		Server.Ensure(rt, player)
		expect(changed()).toBe(false)
		Server.OnHello(rt, player, Fakes.Hello(newPub()))
		expect(changed()).toBe(false) -- already loading
		Server.RunJobs(rt, 1)
		expect(session.State).toBe("Await")
		expect(changed()).toBe(true)
		session.State, session.DrainComplete, session.ReadyFired = "Est", true, true
		Fakes.Advance(rt, Caps.NewKeyCooldown)
		Server.OnHello(rt, player, Fakes.Hello(newPub()))
		expect(session.State).toBe("Keyx")
		expect(session.DrainComplete).toBe(false)
		expect(session.ReadyFired).toBe(false)
		expect(changed()).toBe(true)
		Server.Close(rt, player)
		expect(changed()).toBe(true)
	end)

	it("counts what it fires on the handshake lane", function()
		local lane = rt.Stats.Lanes.H
		local frames, bytes = lane.FramesOut, lane.BytesOut
		toAwait()
		local sent = 0
		for _, f in Fakes.Fires(rt, "H", player) do
			sent += buffer.len(f.Frame)
		end
		expect(lane.FramesOut - frames).toBe(#Fakes.Fires(rt, "H", player))
		expect(lane.BytesOut - bytes).toBe(sent)
	end)

	it("StartAll covers players who joined before the server side started", function()
		local other = Fakes.Player(rt, 23)
		Server.StartAll(rt)
		expect(rt.Sessions[player]).never.toBe(nil)
		expect(rt.Sessions[other]).never.toBe(nil)
	end)

	it("the first Hello creates the session (third call site)", function()
		Server.OnHello(rt, player, Fakes.Hello(newPub()))
		expect(rt.Sessions[player].State).toBe("Keyx")
	end)
end)

describe("Hello pipeline step 1 (shape)", function()
	local function bad(...)
		Server.OnHello(rt, player, ...)
		ps = rt.PlayerStates[player]
	end

	it("strikes low Hello for every malformed shape", function()
		bad()
		bad(Fakes.Hello(newPub()), "extra")
		bad("string")
		bad(buffer.create(49))
		local wrongMsg = Fakes.Hello(newPub())
		buffer.writeu8(wrongMsg, 0, 2)
		bad(wrongMsg)
		local reserved = Fakes.Hello(newPub())
		buffer.writeu8(reserved, 5, 1)
		bad(reserved)
		-- Only bit 0 is defined at byte offset 3.
		bad(Fakes.Hello(newPub(), 9, 0, 2))
		bad(Fakes.Hello(newPub(), 9, 0, 0x81))
		expect(ps.Strikes.Hello).toBe(8)
		expect(rt.Sessions[player].State).toBe("Connecting")
		expect(ps.ScoreHigh).toBe(0)
	end)

	it("rejects a non-canonical X25519 u and accepts all-zero (ServerRandom)", function()
		local nonCanonical = buffer.create(32)
		for i = 1, 30 do
			buffer.writeu8(nonCanonical, i, 0xFF)
		end
		buffer.writeu8(nonCanonical, 0, 0xEE)
		buffer.writeu8(nonCanonical, 31, 0x7F)
		bad(Fakes.Hello(nonCanonical))
		expect(ps.Strikes.Hello).toBe(1)
		local bit255 = buffer.create(32)
		buffer.writeu8(bit255, 31, 0x80)
		bad(Fakes.Hello(bit255))
		expect(ps.Strikes.Hello).toBe(2)
		Server.OnHello(rt, player, Fakes.Hello(nil))
		expect(rt.Sessions[player].State).toBe("Keyx")
	end)

	it("accepts any self-test flags in byte 2 and never strikes them", function()
		Server.OnHello(rt, player, Fakes.Hello(newPub(), 9, Const.ProfileBits.SaltIds + 8 + 4 + 1))
		ps = rt.PlayerStates[player]
		expect(next(ps.Strikes)).toBe(nil)
		expect(rt.Sessions[player].State).toBe("Keyx")
		expect(rt.Stats.Security.CryptoSelfTestFailed).toBe(1)
	end)

	it(
		"counts only failure bits of byte 2: telemetry bits 3-6 are an honest device (Studio x64 sets FlushToZero)",
		function()
			local telemetry = 8 + 16 + 32 + 64
			Server.OnHello(rt, player, Fakes.Hello(newPub(), 9, telemetry))
			expect(rt.Stats.Security.CryptoSelfTestFailed or 0).toBe(0)
			expect(rt.Sessions[player].State).toBe("Keyx")
		end
	)
end)

describe("Hello pipeline steps 2-9", function()
	it("2: a quarantined player's Hello is dropped silently", function()
		Server.Ensure(rt, player)
		rt.PlayerStates[player].Quarantined = true
		Server.OnHello(rt, player, Fakes.Hello(newPub()))
		expect(rt.Sessions[player].State).toBe("Connecting")
		expect(#rt.ServerHandshake.Jobs).toBe(0)
	end)

	it("3: the same Hello while Keyx is silent and queues nothing twice", function()
		local hello = Fakes.Hello(newPub())
		Server.OnHello(rt, player, hello)
		Server.OnHello(rt, player, hello)
		expect(#rt.ServerHandshake.Jobs).toBe(1)
		expect(rt.PlayerStates[player].Rekeys).toBe(0)
	end)

	it("3: the same Hello while Await re-fires the cached Welcome at most once per 2 s", function()
		local pub = newPub()
		local session = toAwait(pub)
		expect(session.State).toBe("Await")
		expect(#welcomes()).toBe(1)
		Server.OnHello(rt, player, Fakes.Hello(pub))
		expect(#welcomes()).toBe(1)
		Fakes.Advance(rt, 2)
		Server.OnHello(rt, player, Fakes.Hello(pub))
		expect(#welcomes()).toBe(2)
		expect(buffer.tostring(welcomes()[2])).toBe(buffer.tostring(welcomes()[1]))
		expect(rt.Stats.Security.WelcomeResent).toBe(1)
		expect(Fakes.Count("X25519.NewJob")).toBe(2)
	end)

	it("3 uses key AND nonce: two ServerRandom Hellos with different nonces are different handshakes", function()
		Server.OnHello(rt, player, Fakes.Hello(nil, 1))
		Fakes.Advance(rt, Caps.NewKeyCooldown)
		Server.OnHello(rt, player, Fakes.Hello(nil, 2))
		expect(rt.PlayerStates[player].Rekeys).toBe(1)
	end)

	it("4: Reject reason 3 while the server is closing", function()
		Server.Ensure(rt, player)
		rt.ServerHandshake.Closing = true
		Server.OnHello(rt, player, Fakes.Hello(newPub()))
		expect(rejects()[1]).toBe(Const.RejectReason.Closing)
		expect(rt.Sessions[player].State).toBe("Connecting")
	end)

	it("5: a new key within 5 s is dropped silently (cooldown), and passes after it", function()
		Server.OnHello(rt, player, Fakes.Hello(newPub()))
		Server.OnHello(rt, player, Fakes.Hello(newPub()))
		expect(rt.Stats.Security.HelloCooldown).toBe(1)
		Fakes.Advance(rt, Caps.NewKeyCooldown)
		Server.OnHello(rt, player, Fakes.Hello(newPub()))
		expect(rt.Stats.Security.HelloCooldown).toBe(1)
		expect(rt.PlayerStates[player].Rekeys).toBe(1)
	end)

	it("5: the first new-key Hello after our REHELLO skips the cooldown and the re-key charge", function()
		local session = toAwait()
		session.State = "Est"
		Server.Rehello(rt, session, Const.Rehello.InboundOverflow)
		Server.OnHello(rt, player, Fakes.Hello(newPub()))
		expect(session.State).toBe("Keyx")
		expect(rt.PlayerStates[player].Rekeys).toBe(0)
		expect(rt.PlayerStates[player].ExpectRehello).toBe(false)
	end)

	it("5: an answer to the REHELLO of a failed Confirm is charged, once", function()
		local session = toAwait()
		session.State = "Est"
		Server.Rehello(rt, session, Const.Rehello.InboundOverflow)
		local state = rt.PlayerStates[player]
		-- Set the flag as ServerExchange.ConfirmMacFailed does.
		state._ChargeRehello = true
		Server.OnHello(rt, player, Fakes.Hello(newPub()))
		expect({ session.State, state.Rekeys, state._ChargeRehello }).toEqual({ "Keyx", 1, false })
	end)

	it("6: Reject reason 1 on a version mismatch; the cooldown caps Rejects", function()
		local hello = Fakes.Hello(newPub())
		buffer.writeu8(hello, 1, 99)
		Server.OnHello(rt, player, hello)
		local again = Fakes.Hello(newPub())
		buffer.writeu8(again, 1, 99)
		Server.OnHello(rt, player, again)
		expect(#rejects()).toBe(1)
		expect(rejects()[1]).toBe(Const.RejectReason.Version)
	end)

	it("a device that cannot seal gets Reject 4, never a strike", function()
		local reasons = {}
		rt.Signals.HandshakeFailed:Connect(function(_, reason, what)
			table.insert(reasons, `{reason} {what}`)
		end)
		Server.OnHello(rt, player, Fakes.Hello(nil, 9, 128)) -- failed ChaCha or BLAKE2s self-test
		expect(rejects()[1]).toBe(4)
		Fakes.Advance(rt, Caps.NewKeyCooldown)
		Server.OnHello(rt, player, Fakes.Hello(nil, 8, 2))
		expect(#rejects()).toBe(2)
		expect(next(rt.PlayerStates[player].Strikes)).toBe(nil)
		-- Report the failed check once per player.
		expect(reasons).toEqual({ "Crypto SelfTest" })
	end)

	it("6b: a hybrid server answers a Hello without Blake3 with Reject 4, never a strike", function()
		local reasons = {}
		rt.Signals.HandshakeFailed:Connect(function(_, reason, what)
			table.insert(reasons, `{reason} {what}`)
		end)
		rt.Profile = Fakes.Profile(Const.Mode.Integrity + Const.ProfileBits.SaltIds + Const.ProfileBits.Blake3)
		Server.OnHello(rt, player, Fakes.Hello(newPub(), 9, 0, 0))
		expect(rejects()).toEqual({ Const.RejectReason.Crypto })
		expect(rt.Stats.Security.CryptoSelfTestFailed).toBe(1)
		expect(next(rt.PlayerStates[player].Strikes)).toBe(nil)
		expect(reasons).toEqual({ "Crypto Blake3" })
		expect(rt.Sessions[player].State).toBe("Connecting")
		Fakes.Advance(rt, Caps.NewKeyCooldown)
		Server.OnHello(rt, player, Fakes.Hello(newPub(), 8, 0, Const.HelloCaps.Blake3))
		expect(#rejects()).toBe(1)
		expect(rt.Sessions[player].State).toBe("Keyx")
		expect(rt.Stats.Security.CryptoSelfTestFailed).toBe(1)
	end)

	it("6b: a Poly1305 server (Profile.Mac, or no Blake3 of its own) accepts a Hello without Blake3", function()
		Server.OnHello(rt, player, Fakes.Hello(newPub(), 9, 0, 0))
		expect(#rejects()).toBe(0)
		expect(rt.Sessions[player].State).toBe("Keyx")
		expect(rt.Stats.Security.CryptoSelfTestFailed or 0).toBe(0)
	end)

	it('6b: "no MAC kernel" proceeds in Mode Off (nothing to seal)', function()
		rt.Profile = Fakes.Profile(Const.Mode.Off)
		Server.OnHello(rt, player, Fakes.Hello(nil, 9, 2))
		expect(#rejects()).toBe(0)
		expect(rt.Sessions[player].State).toBe("Keyx")
	end)

	it("7: at most 3 client-initiated re-keys per Player in live games (low HandshakeBudget)", function()
		Server.OnHello(rt, player, Fakes.Hello(newPub()))
		for _ = 1, 3 do
			Fakes.Advance(rt, Caps.NewKeyCooldown)
			Server.OnHello(rt, player, Fakes.Hello(newPub()))
		end
		ps = rt.PlayerStates[player]
		expect(ps.Rekeys).toBe(3)
		Fakes.Advance(rt, Caps.NewKeyCooldown)
		Server.OnHello(rt, player, Fakes.Hello(newPub()))
		expect(ps.Strikes.HandshakeBudget).toBe(1)
		expect(ps.Rekeys).toBe(3)
	end)

	it("7: with them spent, one more is accepted per RehelloCooldown, counted from the last one", function()
		Server.OnHello(rt, player, Fakes.Hello(newPub()))
		for _ = 1, 3 do
			Fakes.Advance(rt, Caps.NewKeyCooldown)
			Server.OnHello(rt, player, Fakes.Hello(newPub()))
		end
		ps = rt.PlayerStates[player]
		local function refused(): { number }
			Server.OnHello(rt, player, Fakes.Hello(newPub()))
			return { ps.Rekeys, ps.Strikes.HandshakeBudget or 0, rt.Sessions[player].Generation }
		end
		local generation = rt.Sessions[player].Generation
		Fakes.Advance(rt, Caps.RehelloCooldown - 1)
		expect(refused()).toEqual({ 3, 1, generation })
		Fakes.Advance(rt, Caps.NewKeyCooldown)
		local pub = newPub()
		Server.OnHello(rt, player, Fakes.Hello(pub))
		expect({ ps.Rekeys, ps.Strikes.HandshakeBudget }).toEqual({ 4, 1 })
		expect(rt.Sessions[player].State).toBe("Keyx")
		expect(buffer.tostring(rt.Sessions[player].ClientPub)).toBe(buffer.tostring(pub))
		Fakes.Advance(rt, Caps.RehelloCooldown - 1)
		expect(refused()).toEqual({ 4, 2, generation })
	end)

	it("7: Studio is exempt (hot reload)", function()
		rt.Studio = true
		Server.OnHello(rt, player, Fakes.Hello(newPub()))
		for _ = 1, 6 do
			Fakes.Advance(rt, Caps.NewKeyCooldown)
			Server.OnHello(rt, player, Fakes.Hello(newPub()))
		end
		expect(rt.PlayerStates[player].Strikes.HandshakeBudget).toBe(nil)
	end)

	it("8: sheds silently only past the safety net (Caps.HandshakeQueue jobs), and resets the cooldown", function()
		for i = 1, Caps.HandshakeQueue do
			Server.OnHello(rt, Fakes.Player(rt, 1000 + i), Fakes.Hello(newPub()))
		end
		expect(#rt.ServerHandshake.Jobs).toBe(Caps.HandshakeQueue)
		Server.OnHello(rt, player, Fakes.Hello(newPub()))
		ps = rt.PlayerStates[player]
		expect(rt.Stats.Security.HelloShed).toBe(1)
		expect(rt.Sessions[player].State).toBe("Connecting")
		expect(ps.LastNewKeyAt).toBe(-math.huge)
		expect(next(ps.Strikes)).toBe(nil)
	end)

	it("9: a NEW key discards the old session's state; PlayerState survives", function()
		local session = toAwait()
		session.State = "Est"
		session.DrainComplete = true
		F.Records.WriteRehello(session.Rel, 1)
		session.FragRest = 100 -- bytes left in an abandoned upload
		ps = rt.PlayerStates[player]
		ps.ScoreHigh = 8
		Fakes.Advance(rt, Caps.NewKeyCooldown)
		Server.OnHello(rt, player, Fakes.Hello(newPub()))
		expect(session.State).toBe("Keyx")
		expect(session.Rel.Count).toBe(0)
		expect(session.FragRest).toBe(0)
		expect(rt.Stats.Security.RehandshakeDropped >= 1).toBe(true)
		expect(Fakes.Count("Rpc.Rekeyed")).toBe(1)
		expect(rt.PlayerStates[player]).toBe(ps)
		expect(ps.ScoreHigh).toBe(8)
	end)

	it("orders the checks: closing answers before the cooldown, quarantine before everything", function()
		Server.OnHello(rt, player, Fakes.Hello(newPub()))
		rt.ServerHandshake.Closing = true
		-- Closing is step 4, so it takes precedence even inside the cooldown.
		Server.OnHello(rt, player, Fakes.Hello(newPub()))
		expect(rejects()[1]).toBe(Const.RejectReason.Closing)
		rt.PlayerStates[player].Quarantined = true
		Server.OnHello(rt, player, Fakes.Hello(newPub()))
		expect(#rejects()).toBe(1)
	end)
end)

describe("jobs", function()
	it("computes the static key first, then runs the exchange and fires the Welcome", function()
		Server.OnHello(rt, player, Fakes.Hello(newPub()))
		Server.RunJobs(rt, 1)
		local session = rt.Sessions[player]
		expect(session.State).toBe("Await")
		expect(#welcomes()).toBe(1)
		expect(session.WelcomeBytes).never.toBe(nil)
		expect(rt.ServerHandshake.Public).never.toBe(nil)
		expect(rt.Stats.Security.X25519Ops).toBe(2)
		expect(session.Generation).toBe(1)
		expect(session.ConfirmDeadline).toBe(rt.Clock.Now() + rt.Config.Server.ConfirmTimeout)
		expect(Fakes.Count("Drbg.Reseed")).toBe(1)
		expect(Fakes.Last("X25519.NewJob")[3]).toBe("Lazy")
		-- Both tables decode ids chosen by the client. Wire/Ids bounds each cache by
		-- the registry's id map for that direction.
		expect(session.IdsC2S.Known._Dir).toBe("C2S")
		expect(session.IdsS2C.Known._Dir).toBe("S2C")
	end)

	it("computes and publishes the static key from the first Heartbeat, before any Hello", function()
		Fakes.JobSteps = 50
		local beats = 0
		while rt.ServerHandshake.Public == nil and beats < 1000 do
			Server.RunJobs(rt, 0)
			beats += 1
		end
		local public = rt.ServerHandshake.Public
		expect(beats >= 50).toBe(true)
		expect(Fakes.Count("Host.ServerKey")).toBe(1)
		expect(Fakes.Published).toBe(public)
		expect(rt.Stats.Security.X25519Ops).toBe(1)
		Server.RunJobs(rt, 1)
		expect(Fakes.Count("X25519.NewJob")).toBe(1)
		expect(Fakes.Count("Host.ServerKey")).toBe(1)
		toAwait()
		expect(buffer.tostring(Fakes.Last("Handshake.WriteWelcome")[2])).toBe(buffer.tostring(public))
		expect(rt.Stats.Security.X25519Ops).toBe(2)
	end)

	it("Mode Off publishes no key and generates none", function()
		rt.Profile = Fakes.Profile(Const.Mode.Off)
		Server.RunJobs(rt, 1)
		expect(Fakes.Count("X25519.NewJob")).toBe(0)
		expect(Fakes.Published).toBeNil()
	end)

	it("a failed self-test makes and publishes no key (fail closed); ServerRandom is still served", function()
		for _, selfTest in { { Ok = false, Flags = 128, Field = true }, { Ok = true, Flags = 4, Field = false } } do
			rt.Crypto.SelfTest = selfTest
			Server.RunJobs(rt, 1)
			expect(Fakes.Count("X25519.NewJob")).toBe(0)
			expect(Fakes.Count("Host.ServerKey")).toBe(0)
			expect(rt.ServerHandshake.Public).toBeNil()
		end
		Server.OnHello(rt, player, Fakes.Hello(buffer.create(32)))
		Server.RunJobs(rt, 1)
		expect(rt.Sessions[player].State).toBe("Await")
		expect(Fakes.Count("X25519.NewJob")).toBe(0)
		expect(Fakes.Count("Host.ServerKey")).toBe(0)
	end)

	it("is time-budgeted and resumable: a long ladder spans Heartbeats, at least one step each", function()
		Fakes.JobSteps = 50
		Server.OnHello(rt, player, Fakes.Hello(newPub()))
		local beats = 0
		while rt.Sessions[player].State == "Keyx" and beats < 1000 do
			-- Even a zero budget must advance the ladder by one step.
			Server.RunJobs(rt, 0)
			beats += 1
		end
		expect(rt.Sessions[player].State).toBe("Await")
		expect(beats >= 50).toBe(true)
	end)

	it("strikes high BadKey for a low-order key and returns to Connecting", function()
		Server.OnHello(rt, player, Fakes.Hello(Fakes.LowOrderKey()))
		Server.RunJobs(rt, 1)
		local session = rt.Sessions[player]
		expect(session.State).toBe("Connecting")
		expect(rt.PlayerStates[player].Strikes.BadKey).toBe(1)
		expect(#welcomes()).toBe(0)
	end)

	it("a player quarantined for a low-order key takes only their own job out of the queue", function()
		local others = { Fakes.Player(rt, 31), Fakes.Player(rt, 32) }
		Server.OnHello(rt, player, Fakes.Hello(Fakes.LowOrderKey()))
		for _, other in others do
			Server.OnHello(rt, other, Fakes.Hello(newPub()))
		end
		rt.PlayerStates[player].ScoreHigh = Const.Violation.QuarantineAt - 1
		Server.RunJobs(rt, 1)
		expect(rt.Sessions[player].State).toBe("Quarantined")
		expect(#rt.ServerHandshake.Jobs).toBe(0)
		for _, other in others do
			expect(rt.Sessions[other].State).toBe("Await")
		end
	end)

	it("ServerRandom: no curve work for the client; random bytes fill the public-key slot", function()
		Server.OnHello(rt, player, Fakes.Hello(nil))
		Server.RunJobs(rt, 1)
		local call = Fakes.Last("Handshake.WriteWelcome")
		expect(rt.Sessions[player].State).toBe("Await")
		expect(Fakes.Count("X25519.NewJob")).toBe(1)
		expect(buffer.tostring(call[2])).never.toBe(buffer.tostring(rt.ServerHandshake.Public))
	end)

	it("Mode Off: no key exchange at all and an unsealed Welcome", function()
		rt.Profile = Fakes.Profile(Const.Mode.Off)
		Server.OnHello(rt, player, Fakes.Hello(newPub()))
		Server.RunJobs(rt, 1)
		expect(Fakes.Count("X25519.NewJob")).toBe(0)
		expect(Fakes.Last("Handshake.WriteWelcome")[4]).toBe(nil)
		expect(rt.Sessions[player].IdsC2S.Identity).toBe(true)
	end)

	it("puts this player's manifest, the counter and the limits in the Welcome", function()
		local a, b = Fakes.Define("Combat"), Fakes.Define("Shop")
		Fakes.Entries = { { Define = a }, { Define = b } }
		local session = toAwait()
		expect(session.Manifest[1]).toBe(a)
		expect(session.SlotOf[b]).toBe(2)
		local body = Fakes.Bodies[#Fakes.Bodies]
		expect(body.ManifestCtr).toBe(0)
		expect(body.Limits).toBe(rt.Config.Server.Limits)
		expect(#body.Entries).toBe(2)
	end)

	it("skips a job whose session closed or was quarantined, and survives a failing job", function()
		local other = Fakes.Player(rt, 31)
		Server.OnHello(rt, player, Fakes.Hello(newPub()))
		Server.OnHello(rt, other, Fakes.Hello(newPub()))
		Server.Close(rt, player)
		F.Registry.ManifestEntries = function()
			error("registry exploded")
		end
		Server.RunJobs(rt, 1)
		expect(rt.Sessions[other].State).toBe("Connecting")
		expect(rt.Sessions[other].ClientPubKey).toBe(nil)
		expect(Fakes.Last("Log")[1]).toBe("FLUSH_ERROR")
		expect(#rt.ServerHandshake.Jobs).toBe(0)
	end)

	it("a new key starts from nothing: no slot, answer, bound or skipped frame of the old one is left", function()
		local kept, gone = Fakes.Define("Combat"), Fakes.Define("Shop")
		Fakes.Entries = { { Define = kept }, { Define = gone } }
		local session: any = toAwait()
		session.State, session.DrainComplete, session.ReadyFired = "Est", true, true
		session.Acks = { [1] = 0, [2] = 1 }
		session.NotRequired[gone] = true
		session.RSkipped, session.ManifestCtr, session.AmpMax, session.RefAmpMax = 3, 4, 50, 60
		session._SlotSentAt, session._ConfirmTimedOut = { [2] = 1 }, true
		Fakes.Advance(rt, Caps.NewKeyCooldown)
		Fakes.Entries = { { Define = kept } }
		Server.OnHello(rt, player, Fakes.Hello(newPub()))
		Server.RunJobs(rt, 1)
		expect(session.State).toBe("Await")
		expect({ session.Manifest, session.SlotOf[kept], session.SlotOf[gone] }).toEqual({ { kept }, 1, nil })
		expect({ next(session.Acks), next(session.NotRequired) }).toEqual({ nil, nil })
		expect({ session.RSkipped, session.ManifestCtr, session.AmpMax, session.RefAmpMax }).toEqual({ 0, 0, 1, 0 })
		expect(session._SlotSentAt).toBeNil()
		expect({ session.DrainComplete, session.ReadyFired, session._ConfirmTimedOut }).toEqual({ false, false, false })
	end)

	it("keeps the previous keys for the 2 s grace on a re-key", function()
		local session = toAwait()
		local oldKeys = session.Keys
		Fakes.Advance(rt, Caps.NewKeyCooldown)
		Server.OnHello(rt, player, Fakes.Hello(newPub()))
		Server.RunJobs(rt, 1)
		expect(session.PrevKeys).toBe(oldKeys)
		expect(session.PrevUntil).toBe(rt.Clock.Now() + 2)
		expect(session.Generation).toBe(2)
	end)
end)

describe("CONFIRM", function()
	it("moves Await to Est once, with the server nonce; only CONFIRM bit 1 may be set", function()
		local session = toAwait()
		local wrong = buffer.create(8)
		expect(Server.OnConfirm(rt, session, wrong, 0)).toBe(Const.Status.BadControl)
		expect(Server.OnConfirm(rt, session, nonceOf(session), 4)).toBe(Const.Status.BadControl)
		-- Reserved bits must be zero.
		expect(Server.OnConfirm(rt, session, nonceOf(session), 1)).toBe(Const.Status.BadControl)
		expect(Server.OnConfirm(rt, session, nonceOf(session), 1 + 2)).toBe(Const.Status.BadControl)
		expect(session.State).toBe("Await")
		expect(Server.OnConfirm(rt, session, nonceOf(session), 2)).toBe(Const.Status.Ok)
		expect(session.State).toBe("Est")
		expect((session :: any).CanZstd).toBeNil()
		expect(session.WelcomeBytes).toBe(nil)
		expect(Server.OnConfirm(rt, session, nonceOf(session), 0)).toBe(Const.Status.BadControl)
	end)

	it("ends a Lossy period and sends DEFINES for defines registered during Await", function()
		local session = toAwait()
		session.Lossy = true
		local late = Fakes.Define("Late")
		rt.DefineList = { late }
		Fakes.Entries = { { Define = late } }
		Server.OnConfirm(rt, session, nonceOf(session), 0)
		expect(session.Lossy).toBe(false)
		expect(session.SlotOf[late]).toBe(1)
		expect(session.Ctrl._Records[1].Type).toBe("Defines")
	end)
end)

describe("DEFINE_ACK (one-shot per session and slot)", function()
	local session, a, b

	beforeEach(function()
		a, b = Fakes.Define("Combat", 4, 128), Fakes.Define("Shop", 9)
		Fakes.Entries = { { Define = a }, { Define = b } }
		session = toAwait()
		Server.OnConfirm(rt, session, nonceOf(session), 0)
	end)

	it("takes bounds from each possible C2S direction without reading unused directions", function()
		local read = 0
		local unused = setmetatable({}, {
			__index = function()
				read += 1
			end,
		})
		local function codec(amp, refs)
			return { C2S = { Size = { Amp = amp, RefAmp = refs } } }
		end
		a.Record.Members = {
			{ Payload = codec(5, 1), Request = unused, Response = unused },
			{ Payload = {}, Request = codec(7, 4), Response = unused },
			{ Payload = {}, Request = {}, Response = codec(3, 9) },
			{ Payload = {}, Request = {}, Response = {} },
		}
		expect(Server.OnDefineAck(rt, session, { { Slot = 1, Status = 0 } })).toBe(Const.Status.Ok)
		expect(session.AmpMax).toBe(7)
		expect(session.RefAmpMax).toBe(9)
		expect(read).toBe(0)
	end)

	it("installs on the first ACK and raises AmpMax and RefAmpMax", function()
		expect(session.RefAmpMax).toBe(0)
		expect(Server.OnDefineAck(rt, session, { { Slot = 1, Status = 0 } })).toBe(Const.Status.Ok)
		expect(session.Acks[1]).toBe(0)
		expect(session.AmpMax).toBe(4)
		expect(session.RefAmpMax).toBe(128)
		expect(Fakes.Last("Hold.OnAck")[2]).toBe(a)
		-- A later define without zero-byte ref elements must leave both bounds at least
		-- as high.
		expect(Server.OnDefineAck(rt, session, { { Slot = 2, Status = 0 } })).toBe(Const.Status.Ok)
		expect(session.AmpMax).toBe(9)
		expect(session.RefAmpMax).toBe(128)
	end)

	it("refuses a duplicate, a 0 -> 1 flip, an unknown slot and an oversized count", function()
		Server.OnDefineAck(rt, session, { { Slot = 1, Status = 0 } })
		expect(Server.OnDefineAck(rt, session, { { Slot = 1, Status = 0 } })).toBe(Const.Status.BadControl)
		expect(Server.OnDefineAck(rt, session, { { Slot = 1, Status = 1 } })).toBe(Const.Status.BadControl)
		expect(Server.OnDefineAck(rt, session, { { Slot = 3, Status = 0 } })).toBe(Const.Status.BadControl)
		expect(Server.OnDefineAck(rt, session, { { Slot = 2, Status = 0 }, { Slot = 2, Status = 0 } })).toBe(
			Const.Status.BadControl
		)
		local many = {}
		for i = 1, 3 do
			many[i] = { Slot = 2, Status = 0 }
		end
		expect(Server.OnDefineAck(rt, session, many)).toBe(Const.Status.BadControl)
		expect(Server.OnDefineAck(rt, session, { { Slot = 2, Status = 7 } })).toBe(Const.Status.BadControl)
	end)

	it("in Studio takes a second answer; only one that turns from yes to no pardons what is on its way", function()
		rt.Studio = true
		local answer = Server.OnDefineAck
		expect(answer(rt, session, { { Slot = 1, Status = 1 }, { Slot = 2, Status = 0 } })).toBe(Const.Status.Ok)
		expect(next(session.RevokedAt)).toBeNil()
		expect(answer(rt, session, { { Slot = 1, Status = 0 }, { Slot = 2, Status = 1 } })).toBe(Const.Status.Ok)
		expect({ session.RevokedAt[a], session.RevokedAt[b] }).toEqual({ nil, rt.Clock.Now() })
		expect({ session.NotRequired[a], session.NotRequired[b] }).toEqual({ nil, true })
	end)

	it("applies all or nothing", function()
		expect(Server.OnDefineAck(rt, session, { { Slot = 2, Status = 0 }, { Slot = 9, Status = 0 } })).toBe(
			Const.Status.BadControl
		)
		expect(session.Acks[2]).toBe(nil)
		expect(Fakes.Count("Hold.OnAck")).toBe(0)
	end)

	it("a mismatch fails closed for that define only and reports it once", function()
		local reasons = {}
		rt.Signals.HandshakeFailed:Connect(function(_p, reason, define)
			table.insert(reasons, { reason, define })
		end)
		Server.OnDefineAck(rt, session, { { Slot = 2, Status = 1 }, { Slot = 1, Status = 0 } })
		expect(reasons[1][1]).toBe("Schema")
		expect(reasons[1][2]).toBe("Shop")
		expect(session.NotRequired[b]).toBe(true)
		expect(Fakes.Count("Hold.OnAck")).toBe(1)
		expect(Fakes.Last("Log")[1]).toBe("SCHEMA_MISMATCH")
	end)

	it("is refused outside Est", function()
		session.State = "Await"
		expect(Server.OnDefineAck(rt, session, { { Slot = 1, Status = 0 } })).toBe(Const.Status.BadControl)
	end)
end)

describe("REHELLO", function()
	it("writes a control record for Est and a control-only frame request for Await", function()
		local session = toAwait()
		Server.Rehello(rt, session, Const.Rehello.FlushError)
		expect(session.RehelloPending).toBe(Const.Rehello.FlushError)
		expect(#session.Ctrl._Records).toBe(0)
		session.State = "Est"
		Server.Rehello(rt, session, Const.Rehello.InboundOverflow)
		expect(session.Ctrl._Records[1].Reason).toBe(Const.Rehello.InboundOverflow)
		ps = rt.PlayerStates[player]
		expect(ps.ExpectRehello).toBe(true)
		expect(ps.LastRehelloAt).toBe(rt.Clock.Now())
		expect(Fakes.Count("Hold.Undrain")).toBe(2)
		expect(Fakes.Last("Hold.Undrain")[1]).toBe(session)
	end)
end)

describe("RESYNC", function()
	local session
	beforeEach(function()
		session = toAwait()
		Server.OnConfirm(rt, session, nonceOf(session), 0)
		ps = rt.PlayerStates[player]
	end)

	local function count(key: string): number
		return rt.Stats.Security[key] or 0
	end

	it("is honoured as a REHELLO without its record: queues kept for the new keys, the next Hello free", function()
		expect(Server.OnResync(rt, session, Const.LaneId.R)).toBe(Const.Status.Ok)
		expect(count("Resync.Honoured")).toBe(1)
		expect(ps.ExpectRehello).toBe(true)
		expect(ps.LastRehelloAt).toBe(rt.Clock.Now())
		expect(Fakes.Last("Hold.Undrain")[1]).toBe(session)
		expect(#session.Ctrl._Records).toBe(0)
		expect(session.RehelloPending).toBe(nil)
		Server.OnHello(rt, player, Fakes.Hello(newPub()))
		expect(session.State).toBe("Keyx")
		expect(ps.Rekeys).toBe(0)
		expect(count("HelloCooldown")).toBe(0)
	end)

	it("inside the REHELLO cooldown it is throttled: the Hello is a client re-key, charged and cooled down", function()
		Server.Rehello(rt, session, Const.Rehello.InboundOverflow)
		ps.ExpectRehello = false
		Fakes.Advance(rt, Caps.RehelloCooldown - 1)
		local undrains = Fakes.Count("Hold.Undrain")
		expect(Server.OnResync(rt, session, Const.LaneId.B)).toBe(Const.Status.Ok)
		expect(count("Resync.Throttled")).toBe(1)
		expect(count("Resync.Honoured")).toBe(0)
		expect(ps.ExpectRehello).toBe(false)
		expect(Fakes.Count("Hold.Undrain")).toBe(undrains)
		Server.OnHello(rt, player, Fakes.Hello(newPub()))
		expect(ps.Rekeys).toBe(1)
	end)

	it("the cooldown is judged and restarted at the frame's arrival, not when the backlog lets it through", function()
		Server.Rehello(rt, session, Const.Rehello.InboundOverflow)
		ps.ExpectRehello = false
		local rehelloAt = rt.Clock.Now()
		Fakes.Advance(rt, Caps.RehelloCooldown + 12)
		-- The frame arrives 1 second before the cooldown ends. Processing it 12 seconds
		-- after the end must still count it as throttled.
		expect(Server.OnResync(rt, session, Const.LaneId.R, rehelloAt + Caps.RehelloCooldown - 1)).toBe(Const.Status.Ok)
		expect(count("Resync.Throttled")).toBe(1)
		expect(ps.ExpectRehello).toBe(false)
		session.Generation += 1
		-- An arrival exactly at the boundary qualifies and starts the next cooldown at
		-- its arrival time.
		local arrived = rehelloAt + Caps.RehelloCooldown
		expect(Server.OnResync(rt, session, Const.LaneId.R, arrived)).toBe(Const.Status.Ok)
		expect(count("Resync.Honoured")).toBe(1)
		expect(ps.LastRehelloAt).toBe(arrived)
	end)

	it(
		"a Hello waits while the inbound backlog holds R frames of these keys (a held RESYNC may make it free)",
		function()
			local generation = session.Generation
			ps.Inbound.Entries[1] = { Generation = generation - 1 }
			ps.Inbound.Entries[2] = { Generation = generation }
			ps.Inbound.Count = 2
			local lastNewKey = ps.LastNewKeyAt
			Server.OnHello(rt, player, Fakes.Hello(newPub()))
			expect(session.State).toBe("Est")
			expect(session.Generation).toBe(generation)
			-- A retry must leave the client's cooldown unchanged.
			expect(ps.LastNewKeyAt).toBe(lastNewKey)
			expect(ps.Rekeys).toBe(0)
			expect(count("HelloCooldown")).toBe(0)
			-- Frames from an earlier key series cannot affect this Hello.
			ps.Inbound.Entries[2] = nil
			ps.Inbound.Count = 1
			Fakes.Advance(rt, Caps.NewKeyCooldown)
			Server.OnHello(rt, player, Fakes.Hello(newPub()))
			expect(session.State).toBe("Keyx")
			expect(ps.Rekeys).toBe(1)
		end
	)

	it("a Hello that answers a REHELLO never waits for the backlog", function()
		ps.Inbound.Entries[1] = { Generation = session.Generation }
		ps.Inbound.Count = 1
		expect(Server.OnResync(rt, session, Const.LaneId.R)).toBe(Const.Status.Ok)
		Server.OnHello(rt, player, Fakes.Hello(newPub()))
		expect(session.State).toBe("Keyx")
		expect(ps.Rekeys).toBe(0)
	end)

	it("a second RESYNC under the same keys, another lane, or a session not Est is BadControl", function()
		expect(Server.OnResync(rt, session, Const.LaneId.R)).toBe(Const.Status.Ok)
		expect(Server.OnResync(rt, session, Const.LaneId.R)).toBe(Const.Status.BadControl)
		expect(count("Resync.Honoured")).toBe(1)
		expect(count("Resync.Throttled")).toBe(0)
		session.Generation += 1
		expect(Server.OnResync(rt, session, Const.LaneId.U)).toBe(Const.Status.BadControl)
		expect(Server.OnResync(rt, session, Const.LaneId.V)).toBe(Const.Status.BadControl)
		expect(Server.OnResync(rt, session, Const.LaneId.H)).toBe(Const.Status.BadControl)
		session.State = "Await"
		expect(Server.OnResync(rt, session, Const.LaneId.R)).toBe(Const.Status.BadControl)
		session.State = "Est"
		expect(Server.OnResync(rt, session, Const.LaneId.R)).toBe(Const.Status.Ok)
		expect(count("Resync.Throttled")).toBe(1) -- within the first request's cooldown
	end)
end)

describe("inbound overflow inside the REHELLO window", function()
	local session
	beforeEach(function()
		session = toAwait()
		Server.OnConfirm(rt, session, nonceOf(session), 0)
		ps = rt.PlayerStates[player]
		session.Ctrl._Records = {}
	end)

	local function rehellos(): number
		local n = 0
		for _, rec in session.Ctrl._Records do
			if rec.Type == "Rehello" then
				n += 1
			end
		end
		return n
	end

	local function rekey()
		-- Answer REHELLO with fresh keys followed by CONFIRM.
		Server.OnHello(rt, player, Fakes.Hello(newPub()))
		Server.RunJobs(rt, 1)
		session.Ctrl._Records = {}
		Server.OnConfirm(rt, session, nonceOf(session), 0)
	end

	it("first overflow: REHELLO now, Lossy until the re-key", function()
		expect(Server.OnInboundOverflow(rt, session, rt.Clock.Now())).toBe("Rehello")
		expect(session.Lossy).toBe(true)
		expect(session.LossyUntil).toBe(rt.Clock.Now() + Caps.LossySeconds)
		expect(rehellos()).toBe(1)
		rekey()
		expect(session.Lossy).toBe(false)
	end)

	it("a second overflow after an answered REHELLO stays silent until the deferred REHELLO's re-key", function()
		Server.OnInboundOverflow(rt, session, rt.Clock.Now())
		Fakes.Advance(rt, 1)
		rekey()
		expect(session.Lossy).toBe(false)
		Fakes.Advance(rt, 20)
		-- The first REHELLO already has a reply. This new overflow must wait for the
		-- cooldown to end.
		expect(Server.OnInboundOverflow(rt, session, rt.Clock.Now())).toBe("Deferred")
		expect(session.Lossy).toBe(true)
		expect(rehellos()).toBe(0)
		-- At 51 seconds the session must stay silent even past LossySeconds.
		Fakes.Advance(rt, 30)
		Server.Timers(rt, rt.Clock.Now())
		expect(session.Lossy).toBe(true)
		expect(rehellos()).toBe(0)
		expect(Server.OnInboundOverflow(rt, session, rt.Clock.Now())).toBe("Deferred")
		-- At 60 seconds after the first REHELLO the deferred one can leave.
		Fakes.Advance(rt, 9)
		Server.Timers(rt, rt.Clock.Now())
		expect(rehellos()).toBe(1)
		expect(session.Lossy).toBe(true)
		expect(session.LossyUntil).toBe(rt.Clock.Now() + Caps.LossySeconds)
		rekey()
		expect(session.Lossy).toBe(false)
	end)

	it("an ignored deferred REHELLO ends the silence LossySeconds later", function()
		Server.OnInboundOverflow(rt, session, rt.Clock.Now())
		rekey()
		Fakes.Advance(rt, 30)
		Server.OnInboundOverflow(rt, session, rt.Clock.Now())
		Fakes.Advance(rt, 30)
		Server.Timers(rt, rt.Clock.Now())
		expect(rehellos()).toBe(1)
		Fakes.Advance(rt, Caps.LossySeconds)
		Server.Timers(rt, rt.Clock.Now())
		expect(session.Lossy).toBe(false)
	end)

	it("an overflow while the REHELLO is still being answered rides on that re-key", function()
		Server.OnInboundOverflow(rt, session, rt.Clock.Now())
		Fakes.Advance(rt, 3)
		expect(Server.OnInboundOverflow(rt, session, rt.Clock.Now())).toBe("Pending")
		expect(session.Lossy).toBe(true)
		expect(session.LossyUntil).toBe(rt.Clock.Now() - 3 + Caps.LossySeconds)
		rekey()
		expect(session.Lossy).toBe(false)
		expect((session :: any)._RehelloDueAt).toBe(nil)
	end)

	it(
		"an overflow soon after a REHELLO sent for another reason is silent until LossySeconds after that one",
		function()
			Server.Rehello(rt, session, Const.Rehello.Unquarantine)
			local sent = rt.Clock.Now()
			Fakes.Advance(rt, 3)
			expect(Server.OnInboundOverflow(rt, session, rt.Clock.Now())).toBe("Pending")
			expect({ session.Lossy, session.LossyUntil }).toEqual({ true, sent + Caps.LossySeconds })
			expect(rehellos()).toBe(1)
		end
	)

	it("a deferred REHELLO that no longer counts ends the silence, which had no end of its own", function()
		Server.OnInboundOverflow(rt, session, rt.Clock.Now())
		rekey()
		Fakes.Advance(rt, 30)
		expect(Server.OnInboundOverflow(rt, session, rt.Clock.Now())).toBe("Deferred")
		expect(session.LossyUntil).toBe(math.huge)
		session.State = "Keyx"
		Fakes.Advance(rt, 30)
		Server.Timers(rt, rt.Clock.Now())
		expect(session.Lossy).toBe(false)
		expect(rehellos()).toBe(0)
	end)

	it("a key holder who ignored the REHELLO gets no new silence inside the window", function()
		Server.OnInboundOverflow(rt, session, rt.Clock.Now())
		Fakes.Advance(rt, Caps.LossySeconds)
		Server.Timers(rt, rt.Clock.Now())
		expect(session.Lossy).toBe(false)
		Fakes.Advance(rt, 5)
		expect(Server.OnInboundOverflow(rt, session, rt.Clock.Now())).toBe("Ignored")
		expect(session.Lossy).toBe(false)
		-- After the cooldown an overflow again triggers REHELLO and 10 seconds of
		-- silence.
		Fakes.Advance(rt, Caps.RehelloCooldown)
		expect(Server.OnInboundOverflow(rt, session, rt.Clock.Now())).toBe("Rehello")
		expect(session.Lossy).toBe(true)
	end)

	it("frames lost under the new keys keep the silence past that handshake's CONFIRM", function()
		Server.OnInboundOverflow(rt, session, rt.Clock.Now())
		Fakes.Advance(rt, 1)
		Server.OnHello(rt, player, Fakes.Hello(newPub()))
		Server.RunJobs(rt, 1) -- Await under the new keys
		Fakes.Advance(rt, 15)
		expect(Server.OnInboundOverflow(rt, session, rt.Clock.Now())).toBe("Deferred")
		Server.OnConfirm(rt, session, nonceOf(session), 0)
		expect(session.Lossy).toBe(true)
		Fakes.Advance(rt, 44)
		session.Ctrl._Records = {}
		Server.Timers(rt, rt.Clock.Now())
		expect(rehellos()).toBe(1)
	end)
end)

describe("Ready and WaitReady", function()
	it("fires Ready once with the ReadyInfo, Rekeyed on a later handshake", function()
		local infos = {}
		rt.Signals.Ready:Connect(function(_p, info)
			table.insert(infos, info)
		end)
		local session = toAwait()
		Server.OnConfirm(rt, session, nonceOf(session), 0)
		ps = rt.PlayerStates[player]
		ps.StartupDropped, ps.InboundLost = 3, 2
		Fakes.Advance(rt, 0.5)
		Server.OnDrained(rt, session)
		Server.OnDrained(rt, session)
		expect(#infos).toBe(1)
		expect(infos[1].StartupDropped).toBe(3)
		expect(infos[1].InboundLost).toBe(2)
		expect(infos[1].Rekeyed).toBe(false)
		expect(infos[1].HandshakeSeconds).toBeCloseTo(0.5, 6)
		expect(session.ReadyFired).toBe(true)
		Fakes.Advance(rt, Caps.NewKeyCooldown)
		Server.OnHello(rt, player, Fakes.Hello(newPub()))
		expect(session.ReadyFired).toBe(false)
		Server.RunJobs(rt, 1)
		Server.OnConfirm(rt, session, nonceOf(session), 0)
		Server.OnDrained(rt, session)
		expect(infos[2].Rekeyed).toBe(true)
	end)

	it("WaitReady yields until Ready, times out, and ends false on leave", function()
		local session = Server.Ensure(rt, player)
		local results = {}
		rt.Scheduler.Spawn(function()
			table.insert(results, Server.WaitReady(rt, player, nil))
		end)
		rt.Scheduler.Spawn(function()
			table.insert(results, Server.WaitReady(rt, player, 5))
		end)
		expect(#results).toBe(0)
		Fakes.Advance(rt, 5)
		expect(results).toEqual({ false })
		session.State = "Est"
		Server.OnDrained(rt, session)
		expect(results).toEqual({ false, true })
		expect(Server.WaitReady(rt, player, nil)).toBe(true)

		local other = Fakes.Player(rt, 40)
		Server.Ensure(rt, other)
		local left
		rt.Scheduler.Spawn(function()
			left = Server.WaitReady(rt, other, nil)
		end)
		Server.Close(rt, other)
		expect(left).toBe(false)
		expect(rt.ServerHandshake.Waiters[other]).toBe(nil)
	end)

	it("WaitReady: a lone waiter's timeout leaves nothing behind, and a stopped server ends every wait", function()
		local ends = {}
		local function wait(who, timeout)
			rt.Scheduler.Spawn(function()
				table.insert(ends, { who, Server.WaitReady(rt, who, timeout) })
			end)
		end
		Server.Ensure(rt, player)
		wait(player, 5)
		Fakes.Advance(rt, 5)
		expect(ends).toEqual({ { player, false } })
		expect(next(rt.ServerHandshake.Waiters)).toBe(nil)
		table.clear(ends)
		wait(player, nil)
		wait(player, 5)
		Server.Stop(rt)
		expect(ends).toEqual({ { player, false }, { player, false } })
		Fakes.Advance(rt, 5)
		expect(#ends).toBe(2)
	end)

	it("Stop forgets the players waiting for their keys; a Start that is rolled back keeps them", function()
		Server.OnHello(rt, player, Fakes.Hello(newPub()))
		local jobs = rt.ServerHandshake.Jobs
		expect(#jobs).toBe(1)
		Server.Stop(rt, true)
		expect(#jobs).toBe(1)
		Server.Stop(rt)
		expect(#jobs).toBe(0)
	end)

	it("WaitReady answers false at once where it cannot yield and for a player who is not in the game", function()
		local gone = Fakes.Player(rt, 41)
		gone._Present = false
		local ended
		rt.Scheduler.Spawn(function()
			ended = Server.WaitReady(rt, gone, nil)
		end)
		expect(ended).toBe(false)
		local _ = string.gsub("x", "x", function()
			ended = Server.WaitReady(rt, player, nil)
			return nil
		end)
		expect(ended).toBe(false)
		expect(next(rt.ServerHandshake.Waiters)).toBe(nil)
	end)
end)

describe("DEFINES, Revoke, timers, Close", function()
	it("SendDefines assigns the next slots of an Est session only", function()
		local a, b = Fakes.Define("A"), Fakes.Define("B")
		Fakes.Entries = { { Define = a } }
		local session = toAwait()
		Server.SendDefines(rt, session, { b })
		-- A session in Await catches up at CONFIRM.
		expect(session.SlotOf[b]).toBe(nil)
		session.State = "Est"
		Server.SendDefines(rt, session, { a, b })
		expect(session.SlotOf[b]).toBe(2)
		local rec = session.Ctrl._Records[1]
		expect(rec.Type).toBe("Defines")
		expect(#rec.Entries).toBe(1)
		-- Add several defines at once to check that slot order follows record order.
		local c, d = Fakes.Define("C"), Fakes.Define("D")
		Server.SendDefines(rt, session, { d, c })
		expect(session.Ctrl._Records[2].Entries).toEqual({ { Define = d, Slot = 3 }, { Define = c, Slot = 4 } })
		local sent = rt.Clock.Now()
		Fakes.Advance(rt, 5)
		Server.SendDefines(rt, session, { Fakes.Define("E") })
		expect({ session._SlotSentAt[2], session._SlotSentAt[4], session._SlotSentAt[5] }).toEqual({
			sent,
			sent,
			sent + 5,
		})
	end)

	it("Revoke opens the 2 s race window", function()
		local session = Server.Ensure(rt, player)
		local ds = Fakes.Define("Admin")
		Server.Revoke(rt, session, ds)
		expect(session.RevokedAt[ds]).toBe(rt.Clock.Now())
	end)

	describe("Revoke of a define in the session's manifest", function()
		local session, admin, other
		beforeEach(function()
			admin, other = Fakes.Define("Admin"), Fakes.Define("Other")
			Fakes.Entries = { { Define = other }, { Define = admin } }
			session = toAwait()
			Server.OnConfirm(rt, session, nonceOf(session), 0)
			Server.OnDefineAck(rt, session, { { Slot = 1, Status = 0 }, { Slot = 2, Status = 0 } })
			session.Ctrl._Records = {}
		end)

		it("retires the slot, stops sending, releases holds and tells the client with REVOKE", function()
			Server.Revoke(rt, session, admin)
			expect(session.SlotOf[admin]).toBe(nil)
			expect(session.SlotOf[other]).toBe(1)
			expect(session.NotRequired[admin]).toBe(true)
			expect(session.RevokedAt[admin]).toBe(rt.Clock.Now())
			expect(session.Ctrl._Records[1]).toEqual({ Type = "Revoke", Slots = { 2 } })
			expect(Fakes.Last("Hold.ReleaseDefine")[2]).toBe(admin)
			expect(Fakes.Last("Hold.ReleaseDefine")[3]).toBe("NotGranted")
			expect(Fakes.Last("Rpc.Revoked")[1]).toBe(admin)
			expect(Fakes.Last("Datagram.DropDefine")[1]).toBe(admin)
			-- A repeat must preserve the original grace period.
			Fakes.Advance(rt, 1)
			Server.Revoke(rt, session, admin)
			expect(#session.Ctrl._Records).toBe(1)
			expect(session.RevokedAt[admin]).toBe(rt.Clock.Now() - 1)
		end)

		it("records an in-flight ACK of the retired slot without re-enabling the define", function()
			local fresh = Fakes.Define("Fresh")
			Server.SendDefines(rt, session, { fresh })
			-- Revoke before the client acknowledges the grant.
			Server.Revoke(rt, session, fresh)
			local acks = Fakes.Count("Hold.OnAck")
			expect(Server.OnDefineAck(rt, session, { { Slot = 3, Status = 0 } })).toBe(Const.Status.Ok)
			expect(session.Acks[3]).toBe(0)
			expect(Fakes.Count("Hold.OnAck")).toBe(acks)
			expect(session.NotRequired[fresh]).toBe(true)
			expect(Server.OnDefineAck(rt, session, { { Slot = 3, Status = 0 } })).toBe(Const.Status.BadControl)
		end)

		it("a later Grant assigns a NEW slot, and its ACK ends the revoke", function()
			Server.Revoke(rt, session, admin)
			Server.SendDefines(rt, session, { admin })
			expect(session.SlotOf[admin]).toBe(3)
			expect(session.Manifest[3]).toBe(admin)
			expect(session.Ctrl._Records[2].Type).toBe("Defines")
			expect(Server.OnDefineAck(rt, session, { { Slot = 3, Status = 0 } })).toBe(Const.Status.Ok)
			expect(session.RevokedAt[admin]).toBe(nil)
			expect(session.NotRequired[admin]).toBe(nil)
			expect(Fakes.Last("Hold.OnAck")[2]).toBe(admin)
		end)

		it("sends nothing to a session that has no keys yet", function()
			session.TxR = nil
			Server.Revoke(rt, session, admin)
			expect(#session.Ctrl._Records).toBe(0)
			expect(session.SlotOf[admin]).toBe(nil)
		end)

		it("a new key forgets the retired slots with the old manifest", function()
			Server.Revoke(rt, session, admin)
			Fakes.Advance(rt, Caps.NewKeyCooldown)
			Fakes.Entries = { { Define = other } }
			Server.OnHello(rt, player, Fakes.Hello(newPub()))
			Server.RunJobs(rt, 1)
			expect((session :: any)._RevokedSlots).toBe(nil)
			expect(session.RevokedAt[admin]).toBe(nil)
			expect(session.SlotOf[admin]).toBe(nil)
		end)
	end)

	it("ConfirmTimeout reports once", function()
		local failures = {}
		rt.Signals.HandshakeFailed:Connect(function(_p, reason)
			table.insert(failures, reason)
		end)
		local session = toAwait()
		Fakes.Advance(rt, session.ConfirmDeadline - rt.Clock.Now())
		for _ = 1, 3 do
			-- Simulate another player's deadline waking the timer walk.
			rt.ServerHandshake.TimersAt = -math.huge
			Server.Timers(rt, rt.Clock.Now())
		end
		expect(failures).toEqual({ "ConfirmTimeout" })
	end)

	it("HelloTimeout reports once and never kicks by default", function()
		local failures = {}
		rt.Signals.HandshakeFailed:Connect(function(_p, reason)
			table.insert(failures, reason)
		end)
		Server.Ensure(rt, player)
		Fakes.Advance(rt, rt.Config.Server.HelloTimeout)
		Server.Timers(rt, rt.Clock.Now())
		Server.Timers(rt, rt.Clock.Now())
		expect(failures).toEqual({ "HelloTimeout" })
		expect(Fakes.Count("Host.Kick")).toBe(0)
		expect(Fakes.Last("Log")[1]).toBe("HANDSHAKE_TIMEOUT")
	end)

	it("HelloTimeout is Info for a silent client and a Warn with the reason for a refused Hello", function()
		local timeout = rt.Config.Server.HelloTimeout
		local details = {}
		rt.Signals.HandshakeFailed:Connect(function(_p, reason, detail)
			table.insert(details, `{reason}: {tostring(detail)}`)
		end)
		Server.Ensure(rt, player)
		Fakes.Advance(rt, timeout)
		Server.Timers(rt, rt.Clock.Now())
		local silent = Fakes.Last("Log")
		expect(silent[2]).toBe("Info")
		expect(silent[3]).toMatch(`sent no Hello in {timeout} s`)
		local other = Fakes.Player(rt, 22)
		-- A failed ChaCha or BLAKE2s self-test triggers a Crypto rejection.
		Server.OnHello(rt, other, Fakes.Hello(nil, 9, 128))
		Fakes.Advance(rt, timeout)
		Server.Timers(rt, rt.Clock.Now())
		local refused = Fakes.Last("Log")
		expect(refused[2]).toBe("Warn")
		local said = `sent 1 Hello(s) in {timeout} s, none accepted (last refusal: Crypto, SelfTest)`
		expect((string.find(refused[3], said, 1, true))).never.toBeNil()
		expect(rt.Stats.Security.HelloTimeouts).toBe(2)
		expect(rt.Stats.Security.HelloLate).toBe(0)
		-- The callback detail distinguishes refusals even when their reports have the
		-- same kind.
		expect(details).toEqual({ "HelloTimeout: NoHello", "Crypto: SelfTest", "HelloTimeout: Crypto, SelfTest" })
	end)

	it("counts a player who becomes ready after its HelloTimeout as late, once", function()
		Server.Ensure(rt, player)
		Fakes.Advance(rt, rt.Config.Server.HelloTimeout)
		Server.Timers(rt, rt.Clock.Now())
		local session = toAwait()
		Server.OnConfirm(rt, session, nonceOf(session), 0)
		Server.OnDrained(rt, session)
		expect(rt.Stats.Security.HelloLate).toBe(1)
		Fakes.Advance(rt, Caps.NewKeyCooldown)
		Server.OnHello(rt, player, Fakes.Hello(newPub()))
		Server.RunJobs(rt, 1)
		Server.OnConfirm(rt, session, nonceOf(session), 0)
		Server.OnDrained(rt, session)
		expect(rt.Stats.Security.HelloLate).toBe(1)
		expect(rt.Stats.Security.HelloTimeouts).toBe(1)
	end)

	it("an unquarantined player who never keyed gets a fresh HelloTimeout", function()
		local failures = {}
		rt.Signals.HandshakeFailed:Connect(function(_p, reason)
			table.insert(failures, reason)
		end)
		local session = Server.Ensure(rt, player) :: any
		session.State = "Quarantined"
		-- Quarantined players leave no deadline for the timers.
		Server.Timers(rt, rt.Clock.Now())
		Fakes.Advance(rt, 2 * rt.Config.Server.HelloTimeout)
		Server.Unquarantine(rt, session)
		Server.Timers(rt, rt.Clock.Now())
		expect(session.State).toBe("Connecting")
		expect(failures).toEqual({})
		Fakes.Advance(rt, rt.Config.Server.HelloTimeout)
		Server.Timers(rt, rt.Clock.Now())
		expect(failures).toEqual({ "HelloTimeout" })
	end)

	it("ConfirmTimeout keeps the session; KickOnTimeout opts into a kick", function()
		rt.Config.Server.KickOnTimeout = true
		local failures = {}
		rt.Signals.HandshakeFailed:Connect(function(_p, reason)
			table.insert(failures, reason)
		end)
		local session = toAwait()
		Fakes.Advance(rt, rt.Config.Server.ConfirmTimeout)
		Server.Timers(rt, rt.Clock.Now())
		expect(failures).toEqual({ "ConfirmTimeout" })
		expect(session.State).toBe("Await")
		expect(Fakes.Count("Host.Kick")).toBe(1)
		expect(rt.Stats.Security.ConfirmTimeouts).toBe(1)
		expect(rt.Stats.Security.HelloTimeouts).toBe(0)
	end)

	it("ends Lossy 10 s after REHELLO and forgets the previous keys after the grace", function()
		local session = toAwait()
		session.Lossy = true
		session.LossyUntil = rt.Clock.Now() + 10
		session.PrevKeys = {}
		session.PrevRxR = {}
		session.PrevUntil = rt.Clock.Now() + 2
		Server.Timers(rt, rt.Clock.Now()) -- schedule the next walk
		Fakes.Advance(rt, 2)
		Server.Timers(rt, rt.Clock.Now())
		expect(session.PrevKeys).toBe(nil)
		expect(session.Lossy).toBe(true)
		Fakes.Advance(rt, 8)
		Server.Timers(rt, rt.Clock.Now())
		expect(session.Lossy).toBe(false)
	end)

	it("an idle Heartbeat's Timers walk no session until the soonest deadline", function()
		local session = toAwait()
		Server.OnConfirm(rt, session, nonceOf(session), 0)
		-- With no work pending, the next walk requires a wake.
		Server.Timers(rt, rt.Clock.Now())
		local walks = 0
		local sessions = rt.Sessions
		setmetatable(sessions, {
			__iter = function(t)
				walks += 1
				return next, t
			end,
		})
		for _ = 1, 10 do
			Fakes.Advance(rt, 1)
			Server.Timers(rt, rt.Clock.Now())
		end
		expect(walks).toBe(0)
		-- An overflow sets a Lossy deadline that must wake the timer walk in time to
		-- handle it.
		Server.OnInboundOverflow(rt, session, rt.Clock.Now())
		Server.Timers(rt, rt.Clock.Now())
		expect(walks).toBe(1)
		expect(session.Lossy).toBe(true)
		Fakes.Advance(rt, 10)
		Server.Timers(rt, rt.Clock.Now())
		expect(session.Lossy).toBe(false)
		setmetatable(sessions, nil)
	end)

	it("Close marks Closed, dequeues the job and tombstones the player", function()
		Server.OnHello(rt, player, Fakes.Hello(newPub()))
		local session = rt.Sessions[player]
		Server.Close(rt, player)
		expect(session.State).toBe("Closed")
		expect(rt.Sessions[player]).toBe(nil)
		expect(#rt.ServerHandshake.Jobs).toBe(0)
		expect(Lifecycle.IsTombstoned(rt, player)).toBe(true)
		expect(Server.Ensure(rt, player)).toBe(nil)
	end)
end)
