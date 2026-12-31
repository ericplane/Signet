--!nonstrict
-- When both of the client's first two MAC variants fail, the client must reach
-- Poly1305.Fallback.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Net = require(ReplicatedStorage.Packages.Signet)
local SignetTest = require(ReplicatedStorage.DevPackages.SignetTest)

local Signet = ReplicatedStorage.Packages.Signet
local Poly1305 = require(Signet.Security.Poly1305)
local Select = require(Signet.Security.Select)
local ClientExchange = require(Signet.Security.ClientExchange)
local Frame = require(Signet.Security.Frame)
local Const = require(Signet.Core.Const)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local t = Net.T

local Bundle = Net.Define("SecurityMacFallback", {
	Ping = Net.ToClient(t.U16),
})

-- A broken limb layout can corrupt a tag. Change one bit in every tag
-- to simulate that failure.
local function broken(variant)
	return {
		Tag = function(...)
			local a, b, c, d = variant.Tag(...)
			return bit32.bxor(a, 1), b, c, d
		end,
	}
end

local BrokenLazy, BrokenBor = broken(Poly1305.Lazy), broken(Poly1305.Bor)
local realNextMac = Select.NextMac
local restore = {}
afterEach(function()
	Select.NextMac = realNextMac
	for i = #restore, 1, -1 do
		restore[i]()
	end
	table.clear(restore)
end)

-- Start with BrokenLazy and leave BrokenBor and Fallback as the next two choices.
local function breakLadder(crypto)
	local saved = crypto.Poly1305
	table.insert(restore, function()
		crypto.Poly1305 = saved
	end)
	Select.NextMac = function(state)
		if state.Poly1305 == BrokenLazy then
			return BrokenBor
		elseif state.Poly1305 == BrokenBor then
			return Poly1305.Fallback
		elseif state.Poly1305 == Poly1305.Fallback then
			return nil
		end
		return realNextMac(state)
	end
	crypto.Poly1305 = BrokenLazy
end

describe("the client's MAC ladder", function()
	it("reopens a data frame with the last variant when the first two fail", function()
		local sim = SignetTest.Loopback(Bundle, { Players = 1, Seed = 11 })
		table.insert(restore, sim.Destroy)
		local client = sim._ClientRuntime(sim.Players[1])
		local crypto = client.Crypto
		local key = buffer.create(32)
		buffer.fill(key, 0, 0x33, 32)
		local profile = { Mode = Const.Mode.Integrity, TagBytes = 4, SaltIds = true, PlainS2C = false, Blake3 = false }
		local body = buffer.fromstring("signed-frame-payload")
		local good = { ChaCha = crypto.ChaCha, Blake2s = crypto.Blake2s, Poly1305 = Poly1305.Fallback }
		local sealed = Frame.Seal(good, Frame.NewTx(key, 1), profile, false, 0, 0, body, 0, buffer.len(body))
		local rx = Frame.NewRx(key, 1, 64, true)

		breakLadder(crypto)
		local state = { ExtraFlags = 0, CanaryAt = -10 }
		local status = ClientExchange.Reopen(client, state, rx, profile, "R", sealed, Const.Frame.Ok, 1)
		expect(status).toBe(Const.Frame.Ok)
		expect(crypto.Poly1305).toBe(Poly1305.Fallback)
	end)

	it("completes the handshake when the first two variants fail on the Welcome", function()
		local sim = SignetTest.Loopback(Bundle, {
			Players = 1,
			Manual = true,
			Seed = 12,
			Conditions = { Latency = 0.05 },
			Config = { Profile = { ServerToClient = "Signed", Mac = "Poly1305" } },
		})
		table.insert(restore, sim.Destroy)
		local player = sim.Players[1]
		local server, client = sim._ServerRuntime, sim._ClientRuntime(player)
		-- The 50 ms delay gives the engines three frames to load
		-- before Welcome arrives.
		sim.Step()
		assert(server.Crypto ~= nil and client.Crypto ~= nil, "crypto initialized")
		local serverMac = server.Crypto.Poly1305
		table.insert(restore, function()
			server.Crypto.Poly1305 = serverMac
		end)
		server.Crypto.Poly1305 = Poly1305.Fallback
		breakLadder(client.Crypto)
		for _ = 1, 400 do
			if sim.ServerNet.Server.IsReady(player) and sim.ClientNet(player).Client.IsReady() then
				break
			end
			sim.Step()
		end
		expect(sim.ClientNet(player).Client.IsReady()).toBe(true)
		expect(sim.ServerNet.Server.IsReady(player)).toBe(true)
		expect(client.Crypto.Poly1305).toBe(Poly1305.Fallback)
	end)
end)
