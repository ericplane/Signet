--!nonstrict
-- Golden handshake bytes cover the server's exchange and sealed Welcome.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local GroupKey = require(ReplicatedStorage.Packages.Signet.Session.GroupKey)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local Bundle = Net.Define("OffcServerGolden", {
	Ping = Net.ToServer(t.U8),
	Note = Net.ToClient(t.U16),
	Ask = Net.Call(t.U8, t.U8),
	Level = Net.Value(t.U8, { Default = 3 }),
})

-- The recorded handshake uses signed server frames.
local track = Harness.Tracker(true)
afterEach(track.Cleanup)

-- Each handshake frame is compared by byte length and FNV-1a digest, including the tag
-- on signed frames.
local GOLDEN = {
	["Off"] = "hello 1 50:3da9b2f7 | welcome 1 117:41bbc763 | c2sR 16:26a704b4 nil | s2cR 2:ee74221d 55:d9a7275f | keys 32:0b2ae445 32:0b2ae445 32:0b2ae445 32:0b2ae445 32:0b2ae445 | ids 16:69691905 16:69691905 manifest 32:0b2ae445 | nonce 16:e6fdfec9 8:8593591a pub 32:0b2ae445 | group 1 32:0b2ae445 32:0b2ae445 32:0b2ae445 16:69691905 | gen 1 state Est",
	["Integrity X25519"] = "hello 1 50:d4dc1bb1 | welcome 1 121:0a056a6e | c2sR 21:34be6a13 nil | s2cR 62:2ff1c273 nil | keys 32:ab97737e 32:afdc0cc8 32:a34a3973 32:40317c30 32:6de52212 | ids 16:6706a4b2 16:56664aab manifest 32:e1c7162d | nonce 16:6e9b9285 8:c33ddca2 pub 32:fbafba07 | group 1 32:fccf7cb0 32:63992ed3 32:2bc0285b 16:97a93ddc | gen 1 state Est",
	["Integrity ServerRandom"] = "hello 1 50:986ed1db | welcome 1 121:ad8ac3e5 | c2sR 21:49919832 nil | s2cR 62:8fd23553 nil | keys 32:4d431d1c 32:13ee7724 32:ab5c9e5c 32:4bf77fdb 32:68c6acb5 | ids 16:193be62b 16:489732bb manifest 32:a26f74d2 | nonce 16:125922a8 8:c33ddca2 pub 32:0b2ae445 | group 1 32:b6c15c1b 32:a26d5f1c 32:4e80bedc 16:86a31d64 | gen 1 state Est",
}

-- Byte 2 of a HELLO holds the client's self-test flags, which depend on the machine.
local function sameFlags(hello: buffer): buffer
	buffer.writeu8(hello, 2, 0)
	return hello
end

local function digest(b: buffer?): string
	if b == nil then
		return "nil"
	end
	local h = 2166136261
	for i = 0, buffer.len(b) - 1 do
		h = bit32.bxor(h, buffer.readu8(b, i))
		-- Splitting 16777619 into 2^24 + 403 keeps the FNV-1a multiplication exact in
		-- doubles.
		h = bit32.band(bit32.lshift(h, 24) + h * 403, 0xFFFFFFFF)
	end
	return `{buffer.len(b)}:{string.format("%08x", h)}`
end

local function run(mode: string, exchange: string?): string
	local sim = track.Loopback(Bundle, { Mode = mode, Manual = true, Players = 0, Seed = 7 })
	local alice = sim.AddPlayer({ LoadDelay = 0.05, UserId = 4242 })
	if exchange ~= nil then
		sim.ClientNet(alice).Configure({ Client = { KeyExchange = exchange } })
	end
	local helloC2S = Harness.CaptureC2S(sim, alice, "H")
	local welcomeS2C = Harness.CaptureS2C(sim, alice, "H")
	local c2sR = Harness.CaptureC2S(sim, alice, "R")
	local s2cR = Harness.CaptureS2C(sim, alice, "R")
	Harness.StepUntil(sim, function()
		return Harness.Ready(sim, alice)
	end, 300, "Ready")
	Harness.Frames(sim, 4)
	local session = Harness.Session(sim, alice)
	local keys = session.Keys
	local group = GroupKey.Current(Harness.Server(sim))
	local parts = {
		`hello {#helloC2S} {digest(sameFlags(helloC2S[1]))}`,
		`welcome {#welcomeS2C} {digest(welcomeS2C[1])}`,
		`c2sR {digest(c2sR[1])} {digest(c2sR[2])}`,
		`s2cR {digest(s2cR[1])} {digest(s2cR[2])}`,
		`keys {digest(keys.C2S_R)} {digest(keys.C2S_U)} {digest(keys.S2C_R)} {digest(keys.S2C_U)} {digest(keys.S2C_H)}`,
		`ids {digest(keys.IdsC2S)} {digest(keys.IdsS2C)} manifest {digest(session.KManifest)}`,
		`nonce {digest(session.ServerNonce)} {digest(session.ClientNonce)} pub {digest(session.ClientPub)}`,
		`group {group.Epoch} {digest(group.G)} {digest(group.B)} {digest(group.V)} {digest(group.Perm)}`,
		`gen {session.Generation} state {session.State}`,
	}
	return table.concat(parts, " | ")
end

describe("keeps the server's recorded handshake bytes and keys", function()
	for _, case in { { "Off" }, { "Integrity", "X25519" }, { "Integrity", "ServerRandom" } } do
		local name = if case[2] then `{case[1]} {case[2]}` else case[1]
		it(`in {name}`, function()
			local got = run(case[1], case[2])
			-- A second simulation with the same seed must produce the same bytes.
			expect(run(case[1], case[2])).toBe(got)
			if GOLDEN[name] == "" then
				print(`GOLDEN|{name}|{got}`)
			end
			expect(got).toBe(GOLDEN[name])
		end)
	end
end)
