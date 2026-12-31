--!nonstrict
-- The published mode controls client loading. The handshake determines the session
-- mode.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local CryptoLink = require(ReplicatedStorage.Packages.Signet.Core.CryptoLink)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local Internal = Harness.Internal
local Const = Harness.Const
local t = Net.T

local Bundle = Net.Define("IntegrationServerMode", {
	Ping = Net.ToServer(t.U16),
	Note = Net.ToClient(t.U16),
	Wave = Net.ToClient(t.U16, { Broadcast = "Always" }),
})

local track = Harness.Tracker()
afterEach(track.Cleanup)

local ZERO_KEY = string.rep("\0", 32)

local function flowsBothWays(sim, player)
	local pings, notes = {}, {}
	sim.Server.Ping.On(function(p, v)
		if p == player then
			table.insert(pings, v)
		end
	end)
	sim.As(player).Note.On(function(v)
		table.insert(notes, v)
	end)
	sim.As(player).Ping.Fire(4)
	sim.Server.Note.Fire(player, 5)
	sim.Step(2)
	expect(pings).toEqual({ 4 })
	expect(notes).toEqual({ 5 })
end

describe("the published server mode", function()
	for _, mode in Harness.Modes do
		it(`is the server's mode from Start (Mode {mode}), and a told client loads crypto only to sign`, function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local server = Harness.Server(sim)
			local alice = sim.Players[1]
			expect(server.Host.ServerMode(nil)).toBe(mode)
			local client = Harness.Client(sim, alice)
			if mode == "Off" then
				expect(client.Crypto).toBeNil()
				expect(server.Crypto).toBeNil()
			else
				expect(client.Crypto).never.toBeNil()
				expect(server.Crypto).never.toBeNil()
			end
			flowsBothWays(sim, alice)
		end)
	end

	it("never downgrades: a client told Off whose Welcome signs loads crypto and runs its X25519 exchange", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Manual = true, Players = 0 })
		local server = Harness.Server(sim)
		local alice = sim.AddPlayer({ LoadDelay = 0.05 })
		local client = Harness.Client(sim, alice)
		client.Host.ServerMode = function()
			return "Off" -- a stale or changed copy of the attribute
		end
		local hellos = Harness.CaptureC2S(sim, alice, "H")
		Harness.StepUntil(sim, function()
			return Harness.Ready(sim, alice)
		end, 1200, "Ready")
		expect(buffer.readstring(hellos[1], 10, 32)).toBe(ZERO_KEY)
		local last = hellos[#hellos]
		expect(buffer.readstring(last, 10, 32)).never.toBe(ZERO_KEY)
		expect(buffer.readstring(last, 42, 8)).never.toBe(buffer.readstring(hellos[1], 42, 8))
		expect(client.Crypto).never.toBeNil()
		expect(client.Profile.Mode).toBe(Const.Mode.Integrity)
		expect(client.Profile.Byte).toBe(server.Profile.Byte)
		local session = Harness.Session(sim, alice)
		expect(buffer.tostring(session.ClientPub)).toBe(buffer.readstring(last, 10, 32))
		-- The second key must wait out the cooldown.
		expect(Harness.Security(server).HelloCooldown >= 1).toBe(true)
		expect(#sim.Violations(alice)).toBe(0)
		flowsBothWays(sim, alice)
	end)

	it("a client not told the mode loads crypto as before and plays Mode Off", function()
		local sim = track.Loopback(Bundle, { Mode = "Off", Manual = true, Players = 0 })
		local alice = sim.AddPlayer({ LoadDelay = 0.05 })
		local client = Harness.Client(sim, alice)
		client.Host.ServerMode = nil
		local hellos = Harness.CaptureC2S(sim, alice, "H")
		Harness.StepUntil(sim, function()
			return Harness.Ready(sim, alice)
		end, 300, "Ready")
		expect(client.Crypto).never.toBeNil()
		expect(buffer.readstring(hellos[1], 10, 32)).never.toBe(ZERO_KEY)
		expect(Harness.Server(sim).Crypto).toBeNil()
		flowsBothWays(sim, alice)
	end)
end)

describe("a Mode Off server that starts signing before any handshake", function()
	it("loads crypto, republishes, signs every lane and makes a real group key", function()
		local sim = track.Loopback(Bundle, { Mode = "Off", Manual = true, Players = 0 })
		local server = Harness.Server(sim)
		-- Broadcast before anyone joins to create a group key without crypto.
		sim.Server.Wave.FireAll(1)
		sim.Step()
		expect(server.GroupKey.Keys).never.toBeNil()
		expect(server.Crypto).toBeNil()
		sim.ServerNet.Configure({ Profile = { Mode = "Integrity", ServerToClient = "Signed" } })
		expect(server.Crypto).never.toBeNil()
		expect(server.Profile.Mode).toBe(Const.Mode.Integrity)
		expect(server.Host.ServerMode(nil)).toBe("Integrity")
		expect(server.GroupKey.Keys).toBeNil() -- discard the all-zero broadcast keys
		local alice = sim.AddPlayer()
		local frames = Harness.CaptureS2C(sim, alice, "B")
		Harness.StepUntil(sim, function()
			return Harness.Ready(sim, alice)
		end, 600, "Ready")
		local client = Harness.Client(sim, alice)
		expect(client.Crypto).never.toBeNil()
		expect(client.Profile.Mode).toBe(Const.Mode.Integrity)
		local waves = {}
		sim.As(alice).Wave.On(function(v)
			table.insert(waves, v)
		end)
		sim.Server.Wave.FireAll(2)
		sim.Step(2)
		expect(waves).toEqual({ 2 })
		expect(buffer.tostring(server.GroupKey.Keys.B)).never.toBe(ZERO_KEY)
		local last = frames[#frames]
		expect(buffer.len(last) > 2 + server.Profile.TagBytes).toBe(true) -- epoch, seq8, body, tag
		flowsBothWays(sim, alice)
		expect(#sim.Violations(alice)).toBe(0)
		expect(Internal.Runtime.IsReady(server, alice)).toBe(true)
	end)
end)

describe("a profile change before any handshake drops a group key made for the old profile", function()
	local function receives(sim, server)
		local alice = sim.AddPlayer()
		Harness.StepUntil(sim, function()
			return Harness.Ready(sim, alice)
		end, 600, "Ready")
		expect(Harness.Client(sim, alice).Profile.Byte).toBe(server.Profile.Byte)
		local waves = {}
		sim.As(alice).Wave.On(function(v)
			table.insert(waves, v)
		end)
		for i = 1, 5 do
			sim.Server.Wave.FireAll(10 + i)
			sim.Step()
		end
		sim.Step(2)
		expect(waves).toEqual({ 11, 12, 13, 14, 15 })
		expect(#sim.Violations(alice)).toBe(0)
	end

	local cases = {
		{
			-- The broadcast creates a key without crypto. The first Net.Server.Issue
			-- then loads crypto for tickets.
			Name = "Off to Integrity after crypto loaded for tickets (a key made without crypto)",
			Mode = "Off",
			Before = "Broadcast",
			To = { Mode = "Integrity" },
		},
		{
			Name = "Off to Integrity with crypto loaded first (a key with unsalted ids)",
			Mode = "Off",
			Before = "Ensure",
			To = { Mode = "Integrity" },
		},
		{ Name = "Integrity to SaltIds false (a key with salted ids)", Mode = "Integrity", To = { SaltIds = false } },
		{ Name = "Integrity to Off (a key with salted ids)", Mode = "Integrity", To = { Mode = "Off" } },
		{ Name = "4-byte tags to 8-byte ones (a key has one size)", Mode = "Integrity", To = { TagBytes = 8 } },
	}
	for _, case in cases do
		it(case.Name, function()
			local sim = track.Loopback(Bundle, { Mode = case.Mode, Manual = true, Players = 0 })
			local server = Harness.Server(sim)
			if case.Before == "Ensure" then
				CryptoLink.Ensure(server)
			end
			-- Broadcast before anyone joins to create the first group key.
			sim.Server.Wave.FireAll(1)
			sim.Step()
			if case.Before == "Broadcast" then
				CryptoLink.Ensure(server)
			end
			expect(server.GroupKey.Keys).never.toBeNil()
			expect(sim.ServerNet.Configure({ Profile = case.To })).toBeNil()
			expect(server.GroupKey.Keys).toBeNil()
			receives(sim, server)
		end)
	end

	it("keeps the group key when the profile change leaves its derivation alone", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Manual = true, Players = 0 })
		local server = Harness.Server(sim)
		sim.Server.Wave.FireAll(1)
		sim.Step()
		local keys = server.GroupKey.Keys
		expect(keys).never.toBeNil()
		expect(sim.ServerNet.Configure({ Profile = { Mac = "Poly1305" } })).toBeNil()
		expect(server.GroupKey.Keys).toBe(keys)
		receives(sim, server)
	end)
end)
