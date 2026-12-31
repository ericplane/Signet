--!nonstrict
-- Tickets require crypto state even on a Mode Off server.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local jest = JestGlobals.jest
local Security = ReplicatedStorage.Packages.Signet.Security
local exchangeModule = Security:FindFirstChild("ServerExchange")
local exchangeLoaded = false
if exchangeModule ~= nil then
	jest.mock(exchangeModule, function()
		exchangeLoaded = true
		return jest.requireActual(exchangeModule)
	end)
end
local Harness = require(script.Parent.Harness)
local GroupKey = require(ReplicatedStorage.Packages.Signet.Session.GroupKey)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local Bundle = Net.Define("OffcServerTicket", {
	Ping = Net.ToServer(t.U8),
	Trade = Net.ToServer(t.Struct({ ticket = t.Ticket("OffcServerTicketTrade") })),
	Note = Net.ToClient(t.U16),
})

local track = Harness.Tracker()
afterEach(track.Cleanup)

-- Each buffer is recorded by byte length and 32-bit FNV-1a digest.
local GOLDEN =
	"crypto true | hello 1 50:3da9b2f7 | welcome 1 117:b75fe493 | c2sR 16:cf0c6016 nil | s2cR 55:9452037c nil | keys 32:fb938ccf 32:5cb6015e 32:34590cf5 32:ee686a60 32:3854bfca | ids 16:3f728c59 16:02c2eeef manifest 32:0b2ae445 | nonce 16:295541ff 8:8593591a pub 32:0b2ae445 | group 1 32:33b69b96 32:9dd12925 32:2e253a5e 16:dba7f36e | gen 1 state Est ticket string 8"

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

describe("a Mode Off server with a t.Ticket keeps the recorded handshake", function()
	it("bytes, keys and the ticket; Security/ServerExchange linked", function()
		local sim = track.Loopback(Bundle, { Mode = "Off", Manual = true, Players = 0, Seed = 7 })
		local alice = sim.AddPlayer({ LoadDelay = 0.05, UserId = 4242 })
		local helloC2S = Harness.CaptureC2S(sim, alice, "H")
		local welcomeS2C = Harness.CaptureS2C(sim, alice, "H")
		local c2sR = Harness.CaptureC2S(sim, alice, "R")
		local s2cR = Harness.CaptureS2C(sim, alice, "R")
		Harness.StepUntil(sim, function()
			return Harness.Ready(sim, alice)
		end, 300, "Ready")
		Harness.Frames(sim, 4)
		local rt = Harness.Server(sim)
		local session = Harness.Session(sim, alice)
		local k = session.Keys
		local group = GroupKey.Current(rt)
		local ticket = sim.ServerNet.Server.Issue(alice, "OffcServerTicketTrade")
		local got = table.concat({
			`crypto {rt.Crypto ~= nil}`,
			`hello {#helloC2S} {digest(helloC2S[1])}`,
			`welcome {#welcomeS2C} {digest(welcomeS2C[1])}`,
			`c2sR {digest(c2sR[1])} {digest(c2sR[2])}`,
			`s2cR {digest(s2cR[1])} {digest(s2cR[2])}`,
			`keys {digest(k.C2S_R)} {digest(k.C2S_U)} {digest(k.S2C_R)} {digest(k.S2C_U)} {digest(k.S2C_H)}`,
			`ids {digest(k.IdsC2S)} {digest(k.IdsS2C)} manifest {digest(session.KManifest)}`,
			`nonce {digest(session.ServerNonce)} {digest(session.ClientNonce)} pub {digest(session.ClientPub)}`,
			`group {group.Epoch} {digest(group.G)} {digest(group.B)} {digest(group.V)} {digest(group.Perm)}`,
			`gen {session.Generation} state {session.State} ticket {type(ticket)} {#ticket}`,
		}, " | ")
		if GOLDEN == "" then
			print(`GOLDEN|OffTicket|{got}`)
		end
		expect(got).toBe(GOLDEN)
		if exchangeModule ~= nil then
			expect(exchangeLoaded).toBe(true)
		end
	end)
end)
