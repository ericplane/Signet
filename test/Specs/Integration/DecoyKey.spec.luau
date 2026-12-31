--!nonstrict
-- Client-visible send keys act as decoys. Real client sends must still authenticate.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local Signet = ReplicatedStorage.Packages.Signet
local Frame = require(Signet.Security.Frame)
local Ids = require(Signet.Wire.Ids)
local Forge = require(ReplicatedStorage.DevPackages.SignetTest.Forge)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local Internal = Harness.Internal
local Const = Harness.Const
local Runtime = Internal.Runtime
local t = Net.T

local Bundle = Net.Define("IntegrationDecoyKey", {
	Ping = Net.ToServer(t.U8),
	Upload = Net.ToServer(t.Buffer(1024)),
	Fly = Net.ToServer(t.U16, { Delivery = "Unreliable" }),
})
local record = Internal.BundleRecord(Bundle)

local track = Harness.Tracker()
afterEach(track.Cleanup)

local function writeVar(b: buffer, c: number, v: number): number
	while v >= 128 do
		buffer.writeu8(b, c, v % 128 + 128)
		v //= 128
		c += 1
	end
	buffer.writeu8(b, c, v)
	return c + 1
end

-- Forge encodes the event as the client's salted wire id followed by its body.
local function eventPayload(sim, player, path, ...)
	local client = Harness.Client(sim, player)
	local member = record.ByPath[path]
	local body, len = Forge.Encode(Net, member.Schema, member.Tuple, "C2S", ...)
	local id = Ids.Encode(client.Client.IdsC2S, Runtime.Member(client, member).GlobalC2S)
	local payload = buffer.create(len + 5)
	local c = writeVar(payload, 0, id)
	buffer.copy(payload, c, body, 0, len)
	local out = buffer.create(c + len)
	buffer.copy(out, 0, payload, 0, c + len)
	return out
end

local function profileOf(client)
	return { Mode = client.Profile.Mode, TagBytes = client.Profile.TagBytes, Blake3 = client.Profile.Blake3 }
end

-- Check that the visible key behaves as a decoy.
local function sealWith(sim, player, payload, lane, key)
	local client = Harness.Client(sim, player)
	local live = if lane == "U" then client.Client.TxU else client.Client.TxR
	local tx = { Key = key or live.Key, LaneId = live.LaneId, Seq = live.Seq }
	return Frame.Seal(client.Crypto, tx, profileOf(client), lane == "U", 0, 0, payload, 0, buffer.len(payload))
end

-- Use the client's live Tx state as a control.
local function sealLive(sim, player, payload, lane)
	local client = Harness.Client(sim, player)
	local tx = if lane == "U" then client.Client.TxU else client.Client.TxR
	return Frame.Seal(client.Crypto, tx, profileOf(client), lane == "U", 0, 0, payload, 0, buffer.len(payload))
end

local function kinds(list)
	local out = {}
	for _, v in list do
		table.insert(out, v.Kind)
	end
	return out
end

-- Return the first table path from root to a buffer matching one of the keys, or nil if
-- none matches.
local function findKey(root, keys: { [string]: buffer }): string?
	local wanted = {}
	for name, k in keys do
		wanted[buffer.tostring(k)] = name
	end
	local seen = {}
	local function walk(v, path: string): string?
		if type(v) == "buffer" then
			local name = wanted[buffer.tostring(v)]
			return if name then `{path} holds {name}` else nil
		elseif type(v) == "table" and not seen[v] then
			seen[v] = true
			for k, child in next, v do
				local found = walk(child, `{path}.{tostring(k)}`)
				if found then
					return found
				end
			end
		end
		return nil
	end
	return walk(root, "rt")
end

describe("decoy key", function()
	for _, case in { { "R", 1 }, { "R", 600 }, { "U", 1 }, { "U", 600 } } do
		local lane, size = case[1], case[2]
		it(`strikes a {lane} frame sealed with the dumped key DecoyKey and quarantines at once ({size} B)`, function()
			local sim = track.Loopback(Bundle)
			local alice = sim.Players[1]
			local got = 0
			sim.Server.Upload.On(function()
				got += 1
			end)
			sim.Server.Ping.On(function()
				got += 1
			end)
			local payload = if lane == "R"
				then (if size == 1
					then eventPayload(sim, alice, "Ping", 1)
					else eventPayload(sim, alice, "Upload", Harness.Filled(size, 3)))
				else Harness.Noise(size, 4)
			if size > 1 then
				expect(buffer.len(payload) >= Const.Wire.Blake3MinPayload).toBe(true)
			end
			sim.Inject(alice, lane, sealWith(sim, alice, payload, lane))
			sim.Step()
			expect(got).toBe(0)
			local reports = sim.Violations(alice)
			expect(kinds(reports)).toEqual({ "DecoyKey" })
			expect(reports[1].Severity).toBe("Critical")
			expect(reports[1].Quarantined).toBe(true)
			expect(sim.ServerNet.Server.IsQuarantined(alice)).toBe(true)
			local security = Harness.Security(Harness.Server(sim))
			expect(security.DecoyKeys).toBe(1)
			expect(security.MacFailures[lane]).toBe(1)
			expect(security.Quarantines).toBe(1)
		end)
	end

	it('quarantines under Policy "Report" too (a cryptographic kind)', function()
		local sim = track.Loopback(Bundle, { Config = { Server = { Policy = "Report" } } })
		local alice = sim.Players[1]
		sim.Inject(alice, "R", sealWith(sim, alice, eventPayload(sim, alice, "Ping", 1), "R"))
		sim.Step()
		expect(kinds(sim.Violations(alice))).toEqual({ "DecoyKey" })
		expect(sim.ServerNet.Server.IsQuarantined(alice)).toBe(true)
	end)

	it("strikes a frame under any other wrong key Mac, not DecoyKey", function()
		local sim = track.Loopback(Bundle)
		local alice = sim.Players[1]
		for _, size in { 1, 600 } do
			local payload = eventPayload(sim, alice, "Upload", Harness.Filled(size, 5))
			sim.Inject(alice, "R", sealWith(sim, alice, payload, "R", Harness.Noise(32, size)))
			sim.Step()
		end
		expect(kinds(sim.Violations(alice))).toEqual({ "Mac" })
		expect(Harness.PlayerState(sim, alice).Strikes.Mac).toBe(2)
		expect(sim.ServerNet.Server.IsQuarantined(alice)).toBe(false)
		expect(Harness.Security(Harness.Server(sim)).DecoyKeys).toBe(0)
	end)

	it("keeps the client's own traffic and frames sealed with the live Tx states working", function()
		local sim = track.Loopback(Bundle)
		local alice = sim.Players[1]
		local pings, uploads, flies = {}, 0, {}
		sim.Server.Ping.On(function(_, v)
			table.insert(pings, v)
		end)
		sim.Server.Upload.On(function()
			uploads += 1
		end)
		sim.Server.Fly.On(function(_, v)
			table.insert(flies, v)
		end)
		sim.As(alice).Ping.Fire(1)
		-- The real send uses the hidden key for its Blake3 tag.
		sim.As(alice).Upload.Fire(Harness.Noise(900, 6))
		sim.As(alice).Fly.Fire(7)
		sim.Step()
		sim.Inject(alice, "R", sealLive(sim, alice, eventPayload(sim, alice, "Ping", 2), "R"))
		sim.Inject(alice, "R", sealLive(sim, alice, eventPayload(sim, alice, "Upload", Harness.Filled(600, 1)), "R"))
		sim.Inject(alice, "U", sealLive(sim, alice, eventPayload(sim, alice, "Fly", 8), "U"))
		sim.Step()
		expect(pings).toEqual({ 1, 2 })
		expect(uploads).toBe(2)
		expect(flies).toEqual({ 7, 8 })
		expect(#sim.Violations(alice)).toBe(0)
		expect(Harness.Security(Harness.Server(sim)).DecoyKeys).toBe(0)
	end)

	it("leaves no real C2S key, master key or X25519 secret reachable from the client runtime", function()
		local sim = track.Loopback(Bundle)
		local alice = sim.Players[1]
		local client = Harness.Client(sim, alice)
		local cs = client.Client
		local real = Harness.Session(sim, alice).Keys
		expect(findKey(client, { C2S_R = real.C2S_R, C2S_U = real.C2S_U, Master = real.Master })).toBeNil()
		expect(findKey(client, { S2C_R = real.S2C_R })).never.toBeNil()
		expect(buffer.tostring(cs.TxR.Key)).toBe(buffer.tostring(Frame.Decoy(client.Crypto, real.C2S_R)))
		expect(buffer.tostring(cs.TxU.Key)).toBe(buffer.tostring(Frame.Decoy(client.Crypto, real.C2S_U)))
		expect(cs.Keys.C2S_R).toBe(cs.TxR.Key)
		expect(cs.Keys.C2S_U).toBe(cs.TxU.Key)
		expect(cs.Keys.Master).toBeNil()
		expect(cs.Secret).toBeNil()
		-- The client still needs its receive keys to open server frames.
		expect(buffer.tostring(cs.RxR.Key)).toBe(buffer.tostring(real.S2C_R))
	end)

	it("hides the new Tx states after a re-key, and the new decoy is struck too", function()
		local sim = track.Loopback(Bundle)
		local alice = sim.Players[1]
		local client = Harness.Client(sim, alice)
		local oldTx = client.Client.TxR
		local readies = 0
		sim.ServerNet.Server.OnReady(function()
			readies += 1
		end)
		require(Signet.Session.Server).Rehello(Harness.Server(sim), Harness.Session(sim, alice), 2)
		Harness.StepUntil(sim, function()
			return readies == 1
		end, 300, "re-key")
		local cs = client.Client
		expect(cs.TxR).never.toBe(oldTx)
		local real = Harness.Session(sim, alice).Keys
		expect(findKey(client, { C2S_R = real.C2S_R, C2S_U = real.C2S_U, Master = real.Master })).toBeNil()
		expect(buffer.tostring(cs.TxR.Key)).toBe(buffer.tostring(Frame.Decoy(client.Crypto, real.C2S_R)))
		local got = 0
		sim.Server.Ping.On(function()
			got += 1
		end)
		sim.As(alice).Ping.Fire(1)
		sim.Step()
		expect(got).toBe(1)
		sim.Inject(alice, "R", sealWith(sim, alice, eventPayload(sim, alice, "Ping", 2), "R"))
		sim.Step()
		expect(got).toBe(1)
		expect(kinds(sim.Violations(alice))).toEqual({ "DecoyKey" })
		expect(sim.ServerNet.Server.IsQuarantined(alice)).toBe(true)
	end)

	it("treats a decoy from an earlier key series as a plain MAC failure (Mac; in Await a failed CONFIRM)", function()
		-- Once the new session is established the previous decoy matches neither the
		-- current key, the previous key in the grace period nor the new decoy.
		local sim = track.Loopback(Bundle)
		local alice = sim.Players[1]
		local oldDecoy = Harness.Client(sim, alice).Client.TxR.Key
		local readies = 0
		sim.ServerNet.Server.OnReady(function()
			readies += 1
		end)
		require(Signet.Session.Server).Rehello(Harness.Server(sim), Harness.Session(sim, alice), 2)
		Harness.StepUntil(sim, function()
			return readies == 1
		end, 300, "re-key")
		sim.Inject(alice, "R", sealWith(sim, alice, eventPayload(sim, alice, "Ping", 1), "R", oldDecoy))
		sim.Step()
		expect(kinds(sim.Violations(alice))).toEqual({ "Mac" })
		expect(sim.ServerNet.Server.IsQuarantined(alice)).toBe(false)
		expect(Harness.Security(Harness.Server(sim)).DecoyKeys).toBe(0)

		local slow = track.Loopback(Bundle, { Conditions = { Latency = 0.2 } })
		local bob = slow.Players[1]
		Harness.StepUntil(slow, function()
			return Harness.Ready(slow, bob)
		end, 600, "Ready")
		local client = Harness.Client(slow, bob)
		local stale = { Key = client.Client.TxR.Key, LaneId = client.Client.TxR.LaneId, Seq = 0 }
		local payload = eventPayload(slow, bob, "Ping", 1)
		require(Signet.Session.Server).Rehello(Harness.Server(slow), Harness.Session(slow, bob), 2)
		Harness.StepUntil(slow, function()
			return Harness.Session(slow, bob).State == "Await"
		end, 600, "Await")
		slow.Inject(
			bob,
			"R",
			Frame.Seal(client.Crypto, stale, profileOf(client), false, 0, 0, payload, 0, buffer.len(payload))
		)
		expect(#slow.Violations(bob)).toBe(0)
		expect(Harness.Security(Harness.Server(slow)).DecoyKeys).toBe(0)
		expect(Harness.Session(slow, bob).RehelloPending).toBe(Const.Rehello.Crypto)
		Harness.StepUntil(slow, function()
			return Harness.Session(slow, bob).State == "Est" and Harness.Ready(slow, bob)
		end, 600, "re-keyed after the crypto REHELLO")
		expect(#slow.Violations(bob)).toBe(0)
	end)
end)
