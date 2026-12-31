--!nonstrict
-- Malformed client handshakes exercise the server exchange through
-- its public receive path.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local jest = JestGlobals.jest

local Signet = ReplicatedStorage.Packages.Signet
local allowSecurity = false
for _, module in Signet.Security:GetChildren() do
	if module:IsA("ModuleScript") then
		jest.mock(module, function()
			if not allowSecurity then
				error(`src/Security/{module.Name} was required by a Mode Off server`, 0)
			end
			return jest.requireActual(module)
		end)
	end
end

local Harness = require(script.Parent.Parent.Integration.Harness)
local Server = require(Signet.Session.Server)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local Const = Harness.Const
local Internal = Harness.Internal
local Caps = Internal.Defaults.Caps
local t = Net.T

local Bundle = Net.Define("ServerExchangeHostile", {
	Ping = Net.ToServer(t.U8),
	Note = Net.ToClient(t.U16),
})

local track = Harness.Tracker()
afterEach(track.Cleanup)

local FLAGS = Const.SelfTestFlags
-- Keep the player's own client from starting during the case by
-- giving it a long LoadDelay.
local ABSENT = 100000

local EXPECTED: { [string]: string } = {
	["Off Hello: non-canonical key (bit 255)"] = "901 [Hello/Low] h[] Connecting g0 r0 qfalse xfalse | failed[] | logs[VIOLATION] | sec[]",
	["Off Hello: non-canonical key (u = p)"] = "901 [Hello/Low] h[] Connecting g0 r0 qfalse xfalse | failed[] | logs[VIOLATION] | sec[]",
	["Off Hello: all-zero key"] = "901 [] h[M2:117] Await g1 r0 qfalse xfalse | failed[] | logs[] | sec[]",
	["Off Hello: canonical key"] = "901 [] h[M2:117] Await g1 r0 qfalse xfalse | failed[] | logs[] | sec[]",
	["Off Hello: low-order key"] = "901 [] h[M2:117] Await g1 r0 qfalse xfalse | failed[] | logs[] | sec[]",
	["Off Hello: short Hello"] = "901 [Hello/Low] h[] Connecting g0 r0 qfalse xfalse | failed[] | logs[VIOLATION] | sec[]",
	["Off Hello: long Hello"] = "901 [Hello/Low] h[] Connecting g0 r0 qfalse xfalse | failed[] | logs[VIOLATION] | sec[]",
	["Off Hello: empty Hello"] = "901 [Hello/Low] h[] Connecting g0 r0 qfalse xfalse | failed[] | logs[VIOLATION] | sec[]",
	["Off Hello: wrong version"] = "901 [] h[R1] Connecting g0 r0 qfalse xfalse | failed[901:Version] | logs[] | sec[]",
	["Off Hello: caps out of range (2)"] = "901 [Hello/Low] h[] Connecting g0 r0 qfalse xfalse | failed[] | logs[VIOLATION] | sec[]",
	["Off Hello: caps out of range (0xFF)"] = "901 [Hello/Low] h[] Connecting g0 r0 qfalse xfalse | failed[] | logs[VIOLATION] | sec[]",
	["Off Hello: no caps"] = "901 [] h[M2:117] Await g1 r0 qfalse xfalse | failed[] | logs[] | sec[]",
	["Off Hello: reserved byte set"] = "901 [Hello/Low] h[] Connecting g0 r0 qfalse xfalse | failed[] | logs[VIOLATION] | sec[]",
	["Off Hello: flags 0xFF"] = "901 [] h[R4] Connecting g0 r0 qfalse xfalse | failed[901:Crypto] | logs[] | sec[CryptoSelfTestFailed=1]",
	["Off Hello: flag NoMac"] = "901 [] h[M2:117] Await g1 r0 qfalse xfalse | failed[] | logs[] | sec[CryptoSelfTestFailed=1]",
	["Off Hello: flag ArxFailed"] = "901 [] h[R4] Connecting g0 r0 qfalse xfalse | failed[901:Crypto] | logs[] | sec[CryptoSelfTestFailed=1]",
	["Off Hello: flag MacFallback"] = "901 [] h[M2:117] Await g1 r0 qfalse xfalse | failed[] | logs[] | sec[CryptoSelfTestFailed=1]",
	["Off Hello: flag X25519Failed"] = "901 [] h[M2:117] Await g1 r0 qfalse xfalse | failed[] | logs[] | sec[CryptoSelfTestFailed=1]",
	["Off Hello: not a buffer"] = "901 [Hello/Low] h[] Connecting g0 r0 qfalse xfalse | failed[] | logs[VIOLATION] | sec[]",
	["Off Hello: two arguments"] = "901 [Hello/Low] h[] Connecting g0 r0 qfalse xfalse | failed[] | logs[VIOLATION] | sec[]",
	["Off CONFIRM"] = "early 10 Connecting ; wrong 10 Await ; short 10 Await ; flags 10 Await ; right 0 Est ; replay 10 Est ; late 0 Est || 901 [] h[M2:117] Est g1 r0 qfalse xfalse | failed[] | logs[HANDSHAKE_TIMEOUT] | sec[] || 901 [] h[M2:117] Est g1 r0 qfalse xfalse | failed[901:ConfirmTimeout] | logs[HANDSHAKE_TIMEOUT] | sec[ConfirmTimeouts=1]",
	["Off CONFIRM junk"] = "1:Await,1h:Await,2:Await,2h:Await,3:Await,3h:Await,4:Quarantined,4h:Quarantined || 901 [NoConfirm/High,NoConfirm/High] h[M2:117] Quarantined g1 r0 qtrue xfalse | failed[] | logs[VIOLATION,VIOLATION] | sec[FramesIn=4,HelloCooldown=3,Quarantines=1]",
	["Off rate"] = "first:Await:g1,cooldown:Await:g1,answer:Await:g2,budget1:Await:g3,budget2:Await:g4,budget3:Await:g5,budget4:Await:g6,budget5:Await:g7 || 901 [] h[M2:117,M2:117,M2:117,M2:117,M2:117,M2:117,M2:117] Await g7 r5 qfalse xfalse | failed[] | logs[] | sec[HelloCooldown=1]",
	["Off RESYNC"] = "0,10,10,10,10,10,after 10,g2 0,g2 10,g2 10 || 901 [] h[M2:117,M2:117] Est g2 r0 qfalse xtrue | failed[] | logs[DEFINE_NOT_REQUIRED_BY_CLIENT] | sec[Resync.Honoured=2]",
	["Off 50 Hellos"] = "Await=50 sec[]",
	["Integrity Hello: non-canonical key (bit 255)"] = "901 [Hello/Low] h[] Connecting g0 r0 qfalse xfalse | failed[] | logs[VIOLATION] | sec[X25519Ops=1]",
	["Integrity Hello: non-canonical key (u = p)"] = "901 [Hello/Low] h[] Connecting g0 r0 qfalse xfalse | failed[] | logs[VIOLATION] | sec[X25519Ops=1]",
	["Integrity Hello: all-zero key"] = "901 [] h[M2:121] Await g1 r0 qfalse xfalse | failed[] | logs[] | sec[X25519Ops=1]",
	["Integrity Hello: canonical key"] = "901 [] h[M2:121] Await g1 r0 qfalse xfalse | failed[] | logs[] | sec[X25519Ops=2]",
	["Integrity Hello: low-order key"] = "901 [BadKey/High] h[] Connecting g0 r0 qfalse xfalse | failed[] | logs[VIOLATION] | sec[X25519Ops=2]",
	["Integrity Hello: short Hello"] = "901 [Hello/Low] h[] Connecting g0 r0 qfalse xfalse | failed[] | logs[VIOLATION] | sec[X25519Ops=1]",
	["Integrity Hello: long Hello"] = "901 [Hello/Low] h[] Connecting g0 r0 qfalse xfalse | failed[] | logs[VIOLATION] | sec[X25519Ops=1]",
	["Integrity Hello: empty Hello"] = "901 [Hello/Low] h[] Connecting g0 r0 qfalse xfalse | failed[] | logs[VIOLATION] | sec[X25519Ops=1]",
	["Integrity Hello: wrong version"] = "901 [] h[R1] Connecting g0 r0 qfalse xfalse | failed[901:Version] | logs[] | sec[X25519Ops=1]",
	["Integrity Hello: caps out of range (2)"] = "901 [Hello/Low] h[] Connecting g0 r0 qfalse xfalse | failed[] | logs[VIOLATION] | sec[X25519Ops=1]",
	["Integrity Hello: caps out of range (0xFF)"] = "901 [Hello/Low] h[] Connecting g0 r0 qfalse xfalse | failed[] | logs[VIOLATION] | sec[X25519Ops=1]",
	["Integrity Hello: no caps"] = "901 [] h[R4] Connecting g0 r0 qfalse xfalse | failed[901:Crypto] | logs[] | sec[CryptoSelfTestFailed=1,X25519Ops=1]",
	["Integrity Hello: reserved byte set"] = "901 [Hello/Low] h[] Connecting g0 r0 qfalse xfalse | failed[] | logs[VIOLATION] | sec[X25519Ops=1]",
	["Integrity Hello: flags 0xFF"] = "901 [] h[R4] Connecting g0 r0 qfalse xfalse | failed[901:Crypto] | logs[] | sec[CryptoSelfTestFailed=1,X25519Ops=1]",
	["Integrity Hello: flag NoMac"] = "901 [] h[R4] Connecting g0 r0 qfalse xfalse | failed[901:Crypto] | logs[] | sec[CryptoSelfTestFailed=1,X25519Ops=1]",
	["Integrity Hello: flag ArxFailed"] = "901 [] h[R4] Connecting g0 r0 qfalse xfalse | failed[901:Crypto] | logs[] | sec[CryptoSelfTestFailed=1,X25519Ops=1]",
	["Integrity Hello: flag MacFallback"] = "901 [] h[M2:121] Await g1 r0 qfalse xfalse | failed[] | logs[] | sec[CryptoSelfTestFailed=1,X25519Ops=2]",
	["Integrity Hello: flag X25519Failed"] = "901 [] h[M2:121] Await g1 r0 qfalse xfalse | failed[] | logs[] | sec[CryptoSelfTestFailed=1,X25519Ops=1]",
	["Integrity Hello: not a buffer"] = "901 [Hello/Low] h[] Connecting g0 r0 qfalse xfalse | failed[] | logs[VIOLATION] | sec[X25519Ops=1]",
	["Integrity Hello: two arguments"] = "901 [Hello/Low] h[] Connecting g0 r0 qfalse xfalse | failed[] | logs[VIOLATION] | sec[X25519Ops=1]",
	["Integrity CONFIRM"] = "early 10 Connecting ; wrong 10 Await ; short 10 Await ; flags 10 Await ; right 0 Est ; replay 10 Est ; late 0 Est || 901 [] h[M2:121] Est g1 r0 qfalse xfalse | failed[] | logs[HANDSHAKE_TIMEOUT] | sec[X25519Ops=1] || 901 [] h[M2:121] Est g1 r0 qfalse xfalse | failed[901:ConfirmTimeout] | logs[HANDSHAKE_TIMEOUT] | sec[ConfirmTimeouts=1,X25519Ops=1]",
	["Integrity CONFIRM junk"] = "1:Keyx,1h:Await,2:Keyx,2h:Await,3:Await,3h:Await,4:Await,4h:Await || 901 [] h[M2:121,M2:121,M2:121] Await g3 r2 qfalse xfalse | failed[901:Crypto] | logs[] | sec[GateDrops.R=4,HelloCooldown=2,MacFailures.R=3,RehandshakeDropped=1,X25519Ops=1]",
	["Integrity rate"] = "first:Await:g1,cooldown:Await:g1,answer:Await:g2,budget1:Await:g3,budget2:Await:g4,budget3:Await:g5,budget4:Await:g6,budget5:Await:g7 || 901 [] h[M2:121,M2:121,M2:121,M2:121,M2:121,M2:121,M2:121] Await g7 r5 qfalse xfalse | failed[] | logs[] | sec[HelloCooldown=1,X25519Ops=1]",
	["Integrity RESYNC"] = "0,10,10,10,10,10,after 10,g2 0,g2 10,g2 10 || 901 [] h[M2:121,M2:121] Est g2 r0 qfalse xtrue | failed[] | logs[] | sec[Resync.Honoured=2,X25519Ops=1]",
	["Integrity 50 Hellos"] = "Await=50 sec[X25519Ops=26]",
	["Integrity self-test"] = "ok=false zero: 901 [] h[R4] Connecting g0 r0 qfalse xfalse | failed[901:Crypto] | logs[CRYPTO_UNAVAILABLE] | sec[X25519Ops=1] ;; ok=false keyed: 901 [] h[R4] Connecting g0 r0 qfalse xfalse | failed[901:Crypto] | logs[CRYPTO_UNAVAILABLE] | sec[X25519Ops=1] ;; field=false zero: 901 [] h[M2:121] Await g1 r0 qfalse xfalse | failed[] | logs[] | sec[X25519Ops=1] ;; field=false keyed: 901 [] h[R4] Connecting g0 r0 qfalse xfalse | failed[901:Crypto] | logs[CRYPTO_UNAVAILABLE] | sec[X25519Ops=1]",
}

local function hello(key: buffer?, opts: any?): buffer
	local o = opts or {}
	local b = buffer.create(o.Length or Const.HelloLength)
	local function put(at, v)
		if at < buffer.len(b) then
			buffer.writeu8(b, at, v)
		end
	end
	put(0, Const.Msg.Hello)
	put(1, o.Version or Internal.Version.Protocol)
	put(2, o.Flags or 0)
	put(3, o.Caps or Const.HelloCaps.Blake3)
	if o.Reserved then
		put(5, 1)
	end
	if key ~= nil then
		for i = 0, 31 do
			put(10 + i, buffer.readu8(key, i))
		end
	end
	for i = 42, 49 do
		put(i, o.Nonce or 7)
	end
	return b
end

local function key(fill: (number) -> number): buffer
	local k = buffer.create(32)
	for i = 0, 31 do
		buffer.writeu8(k, i, fill(i))
	end
	return k
end

local KEYS = {
	-- The base point u = 9 and the other valid inputs give usable shared secrets.
	Base = key(function(i)
		return if i == 0 then 9 else 0
	end),
	Other = key(function(i)
		return if i == 31 then 0x21 else (i * 37 + 5) % 256
	end),
	Third = key(function(i)
		return if i == 31 then 0x33 else (i * 11 + 3) % 256
	end),
	Fourth = key(function(i)
		return if i == 31 then 0x44 else (i * 13 + 1) % 256
	end),
	-- The low-order point u = 1 gives an all-zero shared secret.
	LowOrder = key(function(i)
		return if i == 0 then 1 else 0
	end),
	-- Test u >= p with bit 255 set and u = p with that bit clear. The latter is
	-- non-canonical by value alone.
	NonCanonical = key(function()
		return 0xFF
	end),
	EqualsP = key(function(i)
		return if i == 0 then 0xED elseif i == 31 then 0x7F else 0xFF
	end),
}

local function flatten(prefix: string, value: any, out: { string })
	if type(value) == "table" then
		for k, v in value do
			flatten(if prefix == "" then tostring(k) else `{prefix}.{k}`, v, out)
		end
	elseif type(value) == "number" and value ~= 0 then
		table.insert(out, `{prefix}={value}`)
	end
end

local function scene(mode: string, players: number?, config: any?)
	local sim = track.Loopback(Bundle, { Mode = mode, Manual = true, Players = 0, Seed = 5, Config = config })
	local list = {}
	local h = {}
	for i = 1, players or 1 do
		local p = sim.AddPlayer({ LoadDelay = ABSENT, UserId = 900 + i })
		list[i] = p
		h[p] = Harness.CaptureS2C(sim, p, "H")
	end
	local failed = {}
	sim.ServerNet.Server.OnHandshakeFailed(function(player, reason)
		table.insert(failed, `{player.UserId}:{reason}`)
	end)
	local logs = Harness.Logs()
	Harness.Frames(sim, 2)
	local rt = Harness.Server(sim)
	-- Wait for the server to publish its static key so key generation does not race the
	-- hostile Hello.
	for _ = 1, 600 do
		if mode == "Off" or rt.ServerHandshake.Public ~= nil then
			break
		end
		Harness.Frames(sim, 1)
	end
	local s = { Sim = sim, Players = list, H = h, Failed = failed, Logs = logs, Rt = rt }
	function s.Hello(p, b, ...)
		sim.Inject(p, "H", b, ...)
	end
	function s.Steps(n)
		Harness.Frames(sim, n or 1)
	end
	-- Wait up to n frames for all listed sessions to leave the Keyx queue.
	function s.Settle(n)
		for _ = 1, n or 400 do
			local busy = false
			for _, p in list do
				local session = Harness.Session(sim, p)
				if session ~= nil and session.State == "Keyx" and (session :: any)._Queued then
					busy = true
				end
			end
			if not busy then
				return
			end
			Harness.Frames(sim, 1)
		end
	end
	function s.Outcome(extra: string?): string
		local parts = {}
		for _, p in list do
			local v = {}
			for _, x in sim.Violations(p) do
				table.insert(v, `{x.Kind}/{x.Severity}`)
			end
			local msgs = {}
			for _, m in h[p] do
				local kind = buffer.readu8(m, 0)
				table.insert(
					msgs,
					if kind == Const.Msg.Reject then `R{buffer.readu8(m, 1)}` else `M{kind}:{buffer.len(m)}`
				)
			end
			local session = Harness.Session(sim, p)
			local ps = Harness.PlayerState(sim, p)
			local state = `{session and session.State} g{session and session.Generation} r{ps and ps.Rekeys}`
			local flags = `q{ps and tostring(ps.Quarantined)} x{ps and tostring(ps.ExpectRehello)}`
			table.insert(parts, `{p.UserId} [{table.concat(v, ",")}] h[{table.concat(msgs, ",")}] {state} {flags}`)
		end
		table.insert(parts, `failed[{table.concat(s.Failed, ",")}]`)
		local codes = {}
		for _, record in s.Logs.Records do
			table.insert(codes, record.Code)
		end
		table.sort(codes)
		table.insert(parts, `logs[{table.concat(codes, ",")}]`)
		local counters = {}
		flatten("", Harness.Security(s.Rt), counters)
		table.sort(counters)
		table.insert(parts, `sec[{table.concat(counters, ",")}]`)
		if extra ~= nil then
			table.insert(parts, extra)
		end
		return table.concat(parts, " | ")
	end
	return s
end

local function check(name: string, got: string)
	if EXPECTED[name] == nil then
		print(`HOSTILE|{name}|{got}`)
	end
	expect(got).toBe(EXPECTED[name])
end

-- Send one Hello to a fresh session and let the queue drain before
-- advancing a few more frames.
local function oneHello(mode: string, b: any, ...: any): string
	local s = scene(mode)
	s.Hello(s.Players[1], b, ...)
	s.Settle()
	s.Steps(3)
	return s.Outcome()
end

local function helloCases(mode: string)
	local cases = {
		{ "non-canonical key (bit 255)", hello(KEYS.NonCanonical) },
		{ "non-canonical key (u = p)", hello(KEYS.EqualsP) },
		{ "all-zero key", hello(nil) },
		{ "canonical key", hello(KEYS.Base) },
		{ "low-order key", hello(KEYS.LowOrder) },
		{ "short Hello", hello(KEYS.Base, { Length = Const.HelloLength - 1 }) },
		{ "long Hello", hello(KEYS.Base, { Length = Const.HelloLength + 1 }) },
		{ "empty Hello", buffer.create(0) },
		{ "wrong version", hello(KEYS.Base, { Version = (Internal.Version.Protocol + 1) % 256 }) },
		{ "caps out of range (2)", hello(KEYS.Base, { Caps = 2 }) },
		{ "caps out of range (0xFF)", hello(KEYS.Base, { Caps = 0xFF }) },
		{ "no caps", hello(KEYS.Base, { Caps = 0 }) },
		{ "reserved byte set", hello(KEYS.Base, { Reserved = true }) },
		{ "flags 0xFF", hello(KEYS.Base, { Flags = 0xFF }) },
		{ "flag NoMac", hello(KEYS.Base, { Flags = FLAGS.NoMac }) },
		{ "flag ArxFailed", hello(KEYS.Base, { Flags = FLAGS.ArxFailed }) },
		{ "flag MacFallback", hello(KEYS.Base, { Flags = FLAGS.MacFallback }) },
		{ "flag X25519Failed", hello(nil, { Flags = FLAGS.X25519Failed }) },
	}
	for _, case in cases do
		it(`Hello: {case[1]}`, function()
			check(`{mode} Hello: {case[1]}`, oneHello(mode, case[2]))
		end)
	end
	it("Hello: not a buffer", function()
		check(`{mode} Hello: not a buffer`, oneHello(mode, "hello" :: any))
	end)
	it("Hello: two arguments", function()
		check(`{mode} Hello: two arguments`, oneHello(mode, hello(KEYS.Base), hello(KEYS.Base)))
	end)
end

-- An all-zero key needs no curve work in either mode, so one Hello
-- takes the session to Await.
local function awaiting(mode: string)
	local s = scene(mode)
	local p = s.Players[1]
	s.Hello(p, hello(nil))
	s.Settle()
	return s, p, Harness.Session(s.Sim, p)
end

local function confirmCases(mode: string)
	it("CONFIRM: wrong proof, unknown flags, early, replayed and late", function()
		local results = {}
		-- Before the first Hello the session is still Connecting.
		local s0 = scene(mode)
		local early = Harness.Session(s0.Sim, s0.Players[1])
		table.insert(results, `early {Server.OnConfirm(s0.Rt, early, buffer.create(8), 0)} {early.State}`)
		local s, _, session = awaiting(mode)
		local nonce = buffer.create(8)
		buffer.copy(nonce, 0, session.ServerNonce, 0, 8)
		local wrong = buffer.create(8)
		buffer.copy(wrong, 0, nonce, 0, 8)
		buffer.writeu8(wrong, 0, (buffer.readu8(wrong, 0) + 1) % 256)
		table.insert(results, `wrong {Server.OnConfirm(s.Rt, session, wrong, 0)} {session.State}`)
		table.insert(results, `short {Server.OnConfirm(s.Rt, session, buffer.create(4), 0)} {session.State}`)
		table.insert(results, `flags {Server.OnConfirm(s.Rt, session, nonce, 0x80)} {session.State}`)
		table.insert(results, `right {Server.OnConfirm(s.Rt, session, nonce, 0)} {session.State}`)
		table.insert(results, `replay {Server.OnConfirm(s.Rt, session, nonce, 0)} {session.State}`)
		-- With KickOnTimeout off, the session survives ConfirmTimeout and can still
		-- accept a late CONFIRM.
		local s2, _, late = awaiting(mode)
		s2.Sim.Run(s2.Rt.Config.Server.ConfirmTimeout + 1)
		local lateNonce = buffer.create(8)
		buffer.copy(lateNonce, 0, late.ServerNonce, 0, 8)
		table.insert(results, `late {Server.OnConfirm(s2.Rt, late, lateNonce, 0)} {late.State}`)
		check(`{mode} CONFIRM`, `{table.concat(results, " ; ")} || {s.Outcome()} || {s2.Outcome()}`)
	end)
	it("CONFIRM frames that do not open (unsigned junk on lane R in Await)", function()
		local s, p = awaiting(mode)
		local log = {}
		for round = 1, 4 do
			local junk = buffer.create(16)
			buffer.writeu8(junk, 0, 1)
			for i = 1, 15 do
				buffer.writeu8(junk, i, (i * 29 + round) % 256)
			end
			s.Sim.Inject(p, "R", junk)
			s.Steps(2)
			local session = Harness.Session(s.Sim, p)
			table.insert(log, `{round}:{session.State}`)
			-- A fresh Hello can answer REHELLO or retry an earlier attempt. An answer
			-- must be exempt from the cooldown.
			s.Hello(p, hello(nil, { Nonce = 20 + round }))
			s.Settle()
			s.Steps(2)
			table.insert(log, `{round}h:{session.State}`)
		end
		check(`{mode} CONFIRM junk`, `{table.concat(log, ",")} || {s.Outcome()}`)
	end)
end

local function rateCases(mode: string)
	it("REHELLO within the cooldown, an answered REHELLO, and the rekey budget", function()
		local s = scene(mode)
		local p = s.Players[1]
		local log = {}
		local function step(label, b)
			s.Hello(p, b)
			s.Settle()
			s.Steps(2)
			local session = Harness.Session(s.Sim, p)
			table.insert(log, `{label}:{session.State}:g{session.Generation}`)
		end
		step("first", hello(nil, { Nonce = 1 }))
		step("cooldown", hello(nil, { Nonce = 2 }))
		Server.Rehello(s.Rt, Harness.Session(s.Sim, p), Const.Rehello.InboundOverflow)
		step("answer", hello(nil, { Nonce = 3 }))
		for i = 1, Caps.ClientRekeysPerPlayer + 2 do
			s.Sim.Run(Caps.NewKeyCooldown + 0.5)
			step(`budget{i}`, hello(nil, { Nonce = 10 + i }))
		end
		check(`{mode} rate`, `{table.concat(log, ",")} || {s.Outcome()}`)
	end)
	it("a RESYNC flood", function()
		local s, p, session = awaiting(mode)
		local nonce = buffer.create(8)
		buffer.copy(nonce, 0, session.ServerNonce, 0, 8)
		Server.OnConfirm(s.Rt, session, nonce, 0)
		local log = {}
		local lanes = Const.LaneId
		for i = 1, 6 do
			table.insert(log, `{Server.OnResync(s.Rt, session, if i % 3 == 0 then lanes.U else lanes.R, nil)}`)
		end
		s.Sim.Run(Caps.RehelloCooldown + 1)
		table.insert(log, `after {Server.OnResync(s.Rt, session, lanes.B, nil)}`)
		s.Hello(p, hello(nil, { Nonce = 40 }))
		s.Settle()
		s.Steps(2)
		local fresh = Harness.Session(s.Sim, p)
		local n2 = buffer.create(8)
		buffer.copy(n2, 0, fresh.ServerNonce, 0, 8)
		Server.OnConfirm(s.Rt, fresh, n2, 0)
		for _ = 1, 3 do
			table.insert(log, `g{fresh.Generation} {Server.OnResync(s.Rt, fresh, lanes.R, s.Sim._MockNet.Now)}`)
		end
		check(`{mode} RESYNC`, `{table.concat(log, ",")} || {s.Outcome()}`)
	end)
	it("50 simultaneous Hellos against the handshake budget", function()
		local s = scene(mode, 50)
		for i, p in s.Players do
			local k = if mode == "Off" or i % 2 == 0
				then nil
				else key(function(j)
					return if j == 31 then 0x20 else (j * 7 + i) % 256
				end)
			s.Hello(p, hello(k, { Nonce = i }))
		end
		local frames = 0
		for _ = 1, 600 do
			local waiting = 0
			for _, p in s.Players do
				if Harness.Session(s.Sim, p).State == "Keyx" then
					waiting += 1
				end
			end
			if waiting == 0 then
				break
			end
			frames += 1
			s.Steps(1)
		end
		s.Steps(2)
		local states = {}
		for _, p in s.Players do
			local st = Harness.Session(s.Sim, p).State
			states[st] = (states[st] or 0) + 1
		end
		local summary = {}
		for st, n in states do
			table.insert(summary, `{st}={n}`)
		end
		table.sort(summary)
		-- The CPU budget splits curve work across frames, so only
		-- the upper bound is repeatable.
		expect(frames < 600).toBe(true)
		local counters = {}
		flatten("", Harness.Security(s.Rt), counters)
		table.sort(counters)
		check(`{mode} 50 Hellos`, `{table.concat(summary, ",")} sec[{table.concat(counters, ",")}]`)
	end)
end

describe("Mode Off server (no src/Security module may load)", function()
	helloCases("Off")
	confirmCases("Off")
	rateCases("Off")
	it("left src/Security unloaded", function()
		expect(require(Signet.Core.CryptoLink).Loaded()).toBe(false)
	end)
end)

describe("Integrity server", function()
	it("loads src/Security from here on", function()
		allowSecurity = true
	end)
	helloCases("Integrity")
	confirmCases("Integrity")
	rateCases("Integrity")
	it("refuses every keyed Hello when its own self-test failed, and serves ServerRandom on a broken field", function()
		local log = {}
		for _, case in
			{
				{ "ok=false zero", { Ok = false, Flags = 4 }, nil },
				{ "ok=false keyed", { Ok = false, Flags = 4 }, KEYS.Base },
				{ "field=false zero", { Ok = true, Field = false, Flags = 0 }, nil },
				{ "field=false keyed", { Ok = true, Field = false, Flags = 0 }, KEYS.Base },
			}
		do
			local s = scene("Integrity")
			local crypto = s.Rt.Crypto
			crypto.SelfTest = table.freeze(case[2])
			s.Hello(s.Players[1], hello(case[3]))
			s.Settle()
			s.Steps(2)
			table.insert(log, `{case[1]}: {s.Outcome()}`)
		end
		check("Integrity self-test", table.concat(log, " ;; "))
	end)
end)
