--!nonstrict
-- These cases check group keys, wire id salting and failed opens, including the zero
-- keys shared in Off mode.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Parent.Integration.Harness)
local Signet = ReplicatedStorage.Packages.Signet
local Ids = require(Signet.Wire.Ids)
local Salt = require(Signet.Security.Salt)
local Plain = require(Signet.Wire.Plain)
local GroupKey = require(Signet.Session.GroupKey)
local Frame = require(Signet.Security.Frame)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local Internal = Harness.Internal
local Const = Harness.Const
local Runtime = Internal.Runtime
local t = Net.T

-- Set CAPTURE to print the reference figures in place of checking them.
local CAPTURE = false

local Bundle = Net.Define("SecurityKeysHostile", {
	Ping = Net.ToServer(t.U8),
	Fly = Net.ToServer(t.U16, { Delivery = "Unreliable" }),
	News = Net.ToClient(t.U8),
	Pos = Net.ToClient(t.U16, { Delivery = "Latest" }),
})
local record = Internal.BundleRecord(Bundle)

local track = Harness.Tracker()
afterEach(track.Cleanup)

local function hex(b: buffer): string
	return (string.gsub(buffer.tostring(b), ".", function(c)
		return string.format("%02x", string.byte(c))
	end))
end

-- The polynomial hash reduces modulo 2^32. The product h * 1000003 stays below 2^52, so
-- doubles hold it exactly.
local function mix(h: number, v: number): number
	return (h * 1000003 + v) % 4294967296
end

local function key16(seed: number): buffer
	local b = buffer.create(16)
	local x = seed
	for i = 0, 3 do
		x = (x * 1103515245 + 12345) % 4294967296
		buffer.writeu32(b, 4 * i, x)
	end
	return b
end

local function golden(name: string, got: any, want: any)
	if CAPTURE then
		print(`GOLDEN {name} = {if type(got) == "string" then `"{got}"` else tostring(got)}`)
		return
	end
	if got ~= want then
		error(`{name}: got {tostring(got)}, recorded {tostring(want)}`, 2)
	end
end

local function writeVar(b: buffer, c: number, v: number): number
	while v >= 128 do
		buffer.writeu8(b, c, v % 128 + 128)
		v //= 128
		c += 1
	end
	buffer.writeu8(b, c, v)
	return c + 1
end

-- Seal with the client's live sender state. Security/Frame uses
-- Wire/Plain for Off mode.
local function sealLive(sim, player, payload: buffer, lane: string): buffer
	local client = Harness.Client(sim, player)
	local tx = if lane == "U" then client.Client.TxU else client.Client.TxR
	local profile = { Mode = client.Profile.Mode, TagBytes = client.Profile.TagBytes, Blake3 = client.Profile.Blake3 }
	return Frame.Seal(client.Crypto, tx, profile, lane == "U", 0, 0, payload, 0, buffer.len(payload))
end

local function kinds(list): string
	local out = {}
	for _, v in list do
		table.insert(out, v.Kind)
	end
	return table.concat(out, ",")
end

local function outcome(sim, player): string
	local security = Harness.Security(Harness.Server(sim))
	local mac = security.MacFailures or {}
	return `{kinds(sim.Violations(player))}|q={tostring(sim.ServerNet.Server.IsQuarantined(player))}`
		.. `|mac={(mac.R or 0) + (mac.U or 0)}|decoy={security.DecoyKeys or 0}|drop={security.RehandshakeDropped or 0}`
end

local GOLD = {
	["salt.k0.dec"] = 3663501836,
	["salt.k0.enc"] = 2639158952,
	["salt.k1.dec"] = 540290976,
	["salt.k1.enc"] = 2269013396,
	["salt.k2.dec"] = 228597856,
	["salt.k2.enc"] = 1928890220,
	["salt.passthrough"] = "0/0 16384/16384 20000/20000 65535/65535 2097152/2097152",
	["salt.permute"] = 2661119629,
}

describe("golden: salted wire ids (Security/Salt, through Wire/Ids)", function()
	it("permutes, salts and unsalts every pool id as recorded", function()
		local h = 0
		local keys = { 0x01234567, 0x89ABCDEF, 0xFEDCBA98, 0x76543210 }
		for _, w in { 8, 14 } do
			for x = 0, 2 ^ w - 1, 7 do
				h = mix(h, Salt.Permute(keys, x, w))
				h = mix(h, Salt.Unpermute(keys, x, w))
			end
		end
		golden("salt.permute", h, GOLD["salt.permute"])
		for name, key in { k1 = key16(1), k2 = key16(0xDEADBEEF), k0 = buffer.create(16) } do
			local enc, dec = Ids.New(key), Ids.New(key)
			local he, hd = 0, 0
			for id = Const.Ids.HotMin, Const.Ids.ColdMax do
				he = mix(he, Ids.Encode(enc, id))
				hd = mix(hd, Ids.Decode(dec, id))
			end
			golden(`salt.{name}.enc`, he, GOLD[`salt.{name}.enc`])
			golden(`salt.{name}.dec`, hd, GOLD[`salt.{name}.dec`])
		end
		local t1 = Ids.New(key16(1))
		local passed = {}
		for _, id in { 0, 16384, 20000, 65535, 2 ^ 21 } do
			table.insert(passed, `{Ids.Encode(t1, id)}/{Ids.Decode(t1, id)}`)
		end
		golden("salt.passthrough", table.concat(passed, " "), GOLD["salt.passthrough"])
		expect(t1.Enc[20000]).toBe(nil)
		expect(t1.Dec[65535]).toBe(nil)
	end)
end)

-- Read the server's current group keys or the keys the client has
-- installed for the given epoch.
local function keysOf(rt, epoch: number?): string
	local st = rt.GroupKey
	local keys
	if epoch == nil then
		keys = st.Keys
	else
		keys = (GroupKey.ForEpoch(rt, epoch, "V", rt.Clock.Now()))
	end
	if keys == nil then
		return "nil"
	end
	return `{keys.Epoch}:{hex(keys.G)}:{hex(keys.B)}:{hex(keys.V)}:{hex(keys.Perm)}`
end

local function broadcastIds(rt): string
	local out = {}
	local ids = GroupKey.BroadcastIds(rt)
	for _, global in { 1, 2, 3, 64, 127, 128, 129, 5000, 16383 } do
		table.insert(out, tostring(Ids.Encode(ids, global)))
	end
	return table.concat(out, ",")
end

GOLD["integrity.e1.server"] =
	"1:84c90a6c04fccb3ef172ba87e3f303ee4838126cad3de7e8c8bcf0adffd1fc92:ad73063144221aa39df2efc726e355fd5e4f267d4b80abea5d0671ed4a7d6512:a7c3a9f01f388024c75736a149c92c13aca995648ff9a71d20754d51f123ec72:e960b54aab589ddc3aad4f5f5d5c67a7"
GOLD["integrity.e1.client"] =
	"1:84c90a6c04fccb3ef172ba87e3f303ee4838126cad3de7e8c8bcf0adffd1fc92:ad73063144221aa39df2efc726e355fd5e4f267d4b80abea5d0671ed4a7d6512:a7c3a9f01f388024c75736a149c92c13aca995648ff9a71d20754d51f123ec72:e960b54aab589ddc3aad4f5f5d5c67a7"
GOLD["integrity.e1.ids"] = "30,3,111,49,116,1213,7094,4349,7303"
GOLD["integrity.e2.server"] =
	"2:69a326752bf0db8e8744f4ecf96b62ac5d23ae668e890146bb2dbca2c6982a49:6f4e9e000437bafdf90081107a71e162a5475141074906e0220e7ca037e03961:9e42374cc1801c92570ac9fa2a80ad7495cd868c437e57edcd54a15daad91e46:60a5f2e4102f34e2a4563f0e107ddc1e"
GOLD["integrity.e2.client"] =
	"2:69a326752bf0db8e8744f4ecf96b62ac5d23ae668e890146bb2dbca2c6982a49:6f4e9e000437bafdf90081107a71e162a5475141074906e0220e7ca037e03961:9e42374cc1801c92570ac9fa2a80ad7495cd868c437e57edcd54a15daad91e46:60a5f2e4102f34e2a4563f0e107ddc1e"
GOLD["integrity.e2.ids"] = "28,82,49,30,16,9636,15201,2899,3946"
GOLD["integrity.e1.retired"] = "true:true:true:true:2"
-- Mode Off uses a zero group key and consumes no random bytes for it.
GOLD["off.e1.server"] =
	"1:0000000000000000000000000000000000000000000000000000000000000000:0000000000000000000000000000000000000000000000000000000000000000:0000000000000000000000000000000000000000000000000000000000000000:00000000000000000000000000000000"
GOLD["off.e1.client"] =
	"1:0000000000000000000000000000000000000000000000000000000000000000:0000000000000000000000000000000000000000000000000000000000000000:0000000000000000000000000000000000000000000000000000000000000000:00000000000000000000000000000000"
GOLD["off.e1.ids"] = "1,2,3,64,127,128,129,5000,16383"

describe("golden: group keys per epoch (Security/GroupKeys; Off's zero key)", function()
	it("Integrity derives and rotates the recorded keys on both sides (seed 1)", function()
		local sim = track.Loopback(Bundle, { Players = 1 })
		local alice = sim.Players[1]
		local news = 0
		sim.As(alice).News.On(function()
			news += 1
		end)
		sim.Server.News.FireAll(1)
		Harness.StepUntil(sim, function()
			return news == 1
		end, 300, "the first broadcast")
		local server, client = Harness.Server(sim), Harness.Client(sim, alice)
		golden("integrity.e1.server", keysOf(server), GOLD["integrity.e1.server"])
		golden("integrity.e1.client", keysOf(client, 1), GOLD["integrity.e1.client"])
		golden("integrity.e1.ids", broadcastIds(server), GOLD["integrity.e1.ids"])
		sim.ServerNet.Server.RotateGroupKey()
		sim.Run(6)
		sim.Server.News.FireAll(2)
		Harness.StepUntil(sim, function()
			return news == 2
		end, 300, "the broadcast after the rotation")
		golden("integrity.e2.server", keysOf(server), GOLD["integrity.e2.server"])
		golden("integrity.e2.client", keysOf(client, 2), GOLD["integrity.e2.client"])
		golden("integrity.e2.ids", broadcastIds(server), GOLD["integrity.e2.ids"])
		-- For epoch 1, B must give StaleEpoch immediately. V keeps the keys for a 2 s
		-- grace period before forgetting them.
		local now = client.Clock.Now()
		local b1 = GroupKey.ForEpoch(client, 1, "B", now)
		local v1 = GroupKey.ForEpoch(client, 1, "V", now)
		local late = GroupKey.ForEpoch(client, 1, "V", now + 3)
		local future = GroupKey.ForEpoch(client, 9, "B", now)
		golden(
			"integrity.e1.retired",
			`{b1 == nil}:{v1 ~= nil}:{late == nil}:{future == nil}:{client.Stats.Security.StaleEpoch or 0}`,
			GOLD["integrity.e1.retired"]
		)
	end)

	it("Off holds epoch 1 under the shared zero keys and sends a zero REKEY key", function()
		local sim = track.Loopback(Bundle, { Mode = "Off", Players = 1 })
		local alice = sim.Players[1]
		local news = 0
		sim.As(alice).News.On(function()
			news += 1
		end)
		sim.Server.News.FireAll(1)
		Harness.StepUntil(sim, function()
			return news == 1
		end, 300, "the first broadcast")
		local server, client = Harness.Server(sim), Harness.Client(sim, alice)
		golden("off.e1.server", keysOf(server), GOLD["off.e1.server"])
		golden("off.e1.client", keysOf(client, 1), GOLD["off.e1.client"])
		golden("off.e1.ids", broadcastIds(server), GOLD["off.e1.ids"])
	end)
end)

-- Put the supplied wire id directly before the client event body.
local function rawEvent(wireId: number, byte: number): buffer
	local b = buffer.create(8)
	local c = writeVar(b, 0, wireId)
	buffer.writeu8(b, c, byte)
	local out = buffer.create(c + 1)
	buffer.copy(out, 0, b, 0, c + 1)
	return out
end

local function rekeyShaped(): buffer
	local b = buffer.create(2 + Const.RekeyBodyLength)
	buffer.writeu8(b, 0, 0)
	buffer.writeu8(b, 1, Const.Ctrl.Rekey)
	buffer.writeu8(b, 2, 1)
	return b
end

local HOSTILE = {
	{ "rekey.R", "R", rekeyShaped },
	{ "rekey.U", "U", rekeyShaped },
	{
		"id.hot",
		"R",
		function()
			return rawEvent(126, 1)
		end,
	},
	{
		"id.cold",
		"R",
		function()
			return rawEvent(9000, 1)
		end,
	},
	{
		"id.outside",
		"R",
		function()
			return rawEvent(20000, 1)
		end,
	},
	{
		"id.huge",
		"U",
		function()
			return rawEvent(2 ^ 21, 1)
		end,
	},
}
GOLD["hostile.Integrity.plain.id.cold"] = "UnknownId|q=false|mac=0|decoy=0|drop=0|pings=1"
GOLD["hostile.Integrity.plain.id.hot"] = "UnknownId|q=false|mac=0|decoy=0|drop=0|pings=1"
GOLD["hostile.Integrity.plain.id.huge"] = "Malformed|q=false|mac=0|decoy=0|drop=0|pings=1"
GOLD["hostile.Integrity.plain.id.outside"] = "UnknownId|q=false|mac=0|decoy=0|drop=0|pings=1"
GOLD["hostile.Integrity.plain.rekey.R"] = "BadControl|q=false|mac=0|decoy=0|drop=0|pings=1"
GOLD["hostile.Integrity.plain.rekey.U"] = "BadControl|q=false|mac=0|decoy=0|drop=0|pings=1"
GOLD["hostile.Integrity.salted.id.cold"] = "UnknownId|q=false|mac=0|decoy=0|drop=0|pings=1"
GOLD["hostile.Integrity.salted.id.hot"] = "UnknownId|q=false|mac=0|decoy=0|drop=0|pings=1"
GOLD["hostile.Integrity.salted.id.huge"] = "Malformed|q=false|mac=0|decoy=0|drop=0|pings=1"
GOLD["hostile.Integrity.salted.id.outside"] = "UnknownId|q=false|mac=0|decoy=0|drop=0|pings=1"
GOLD["hostile.Integrity.salted.rekey.R"] = "BadControl|q=false|mac=0|decoy=0|drop=0|pings=1"
GOLD["hostile.Integrity.salted.rekey.U"] = "BadControl|q=false|mac=0|decoy=0|drop=0|pings=1"
GOLD["hostile.Off.salted.id.cold"] = "UnknownId|q=false|mac=0|decoy=0|drop=0|pings=1"
GOLD["hostile.Off.salted.id.hot"] = "UnknownId|q=false|mac=0|decoy=0|drop=0|pings=1"
GOLD["hostile.Off.salted.id.huge"] = "Malformed|q=false|mac=0|decoy=0|drop=0|pings=1"
GOLD["hostile.Off.salted.id.outside"] = "UnknownId|q=false|mac=0|decoy=0|drop=0|pings=1"
GOLD["hostile.Off.salted.rekey.R"] = "BadControl|q=false|mac=0|decoy=0|drop=0|pings=1"
GOLD["hostile.Off.salted.rekey.U"] = "BadControl|q=false|mac=0|decoy=0|drop=0|pings=1"

describe("hostile: forged records and ids", function()
	for _, mode in { "Integrity", "Off" } do
		for _, salt in { true, false } do
			if mode == "Off" and not salt then
				continue
			end
			it(
				`{mode}{if salt then "" else ", SaltIds false"}: REKEY-shaped records and ids outside the table`,
				function()
					for _, case in HOSTILE do
						local name = `hostile.{mode}.{if salt then "salted" else "plain"}.{case[1]}`
						local options = { Players = 2, Config = { Profile = { SaltIds = salt } } }
						if mode == "Off" then
							options.Mode = "Off"
							options.Config = nil
						end
						local sim = track.Loopback(Bundle, options)
						local alice, bob = sim.Players[1], sim.Players[2]
						local pings = 0
						sim.Server.Ping.On(function()
							pings += 1
						end)
						sim.Inject(alice, case[2], sealLive(sim, alice, case[3](), case[2]))
						sim.Step(2)
						sim.As(bob).Ping.Fire(1)
						sim.Step(3)
						golden(name, `{outcome(sim, alice)}|pings={pings}`, GOLD[name])
					end
				end
			)
		end
	end
end)

GOLD["failed.decoy.R"] = "DecoyKey|q=true|mac=1|decoy=1|drop=0|pings=1"
GOLD["failed.decoy.U"] = "DecoyKey|q=true|mac=1|decoy=1|drop=0|pings=1"
GOLD["failed.previous.grace"] = "|q=false|mac=1|decoy=0|drop=1|pings=1"
GOLD["failed.previous.late"] = "Mac|q=false|mac=2|decoy=0|drop=1|pings=1"

-- A copy made from visible sender fields contains only the decoy key. Compare its
-- frames with the live sender's.
local function sealDumped(sim, player, payload: buffer, lane: string): buffer
	local client = Harness.Client(sim, player)
	local live = if lane == "U" then client.Client.TxU else client.Client.TxR
	local tx = { Key = live.Key, LaneId = live.LaneId, Seq = live.Seq }
	local profile = { Mode = client.Profile.Mode, TagBytes = client.Profile.TagBytes, Blake3 = client.Profile.Blake3 }
	return Frame.Seal(client.Crypto, tx, profile, lane == "U", 0, 0, payload, 0, buffer.len(payload))
end

describe("hostile: frames that fail to open (Security/Decoy)", function()
	it("a frame under the dumped decoy key: DecoyKey, quarantined at once, on R and on U", function()
		for _, lane in { "R", "U" } do
			local sim = track.Loopback(Bundle, { Players = 2 })
			local alice, bob = sim.Players[1], sim.Players[2]
			local pings = 0
			sim.Server.Ping.On(function()
				pings += 1
			end)
			local member = record.ByPath[if lane == "R" then "Ping" else "Fly"]
			local global = Runtime.Member(Harness.Client(sim, alice), member).GlobalC2S
			local wire = Ids.Encode(Harness.Client(sim, alice).Client.IdsC2S, global)
			sim.Inject(alice, lane, sealDumped(sim, alice, rawEvent(wire, 1), lane))
			sim.Step(2)
			sim.As(bob).Ping.Fire(1)
			sim.Step(3)
			golden(`failed.decoy.{lane}`, `{outcome(sim, alice)}|pings={pings}`, GOLD[`failed.decoy.{lane}`])
		end
	end)

	it("a frame under the previous keys: dropped silently inside the re-key grace, a Mac strike after it", function()
		local sim = track.Loopback(Bundle, { Players = 2 })
		local alice, bob = sim.Players[1], sim.Players[2]
		local pings = 0
		sim.Server.Ping.On(function()
			pings += 1
		end)
		local client = Harness.Client(sim, alice)
		local member = record.ByPath.Ping
		-- Security/Frame still has the previous hidden key for the live sender.
		local oldTx = client.Client.TxR
		local oldIds = client.Client.IdsC2S
		local profile =
			{ Mode = client.Profile.Mode, TagBytes = client.Profile.TagBytes, Blake3 = client.Profile.Blake3 }
		local function oldFrame(): buffer
			local wire = Ids.Encode(oldIds, Runtime.Member(client, member).GlobalC2S)
			local payload = rawEvent(wire, 1)
			return Frame.Seal(client.Crypto, oldTx, profile, false, 0, 0, payload, 0, buffer.len(payload))
		end
		require(Signet.Session.Server).Rehello(Harness.Server(sim), Harness.Session(sim, alice), 1)
		Harness.StepUntil(sim, function()
			return Harness.Ready(sim, alice) and client.Client.TxR ~= oldTx
		end, 600, "re-keyed after the REHELLO")
		sim.Inject(alice, "R", oldFrame())
		sim.Step(2)
		sim.As(bob).Ping.Fire(1)
		sim.Step(3)
		golden("failed.previous.grace", `{outcome(sim, alice)}|pings={pings}`, GOLD["failed.previous.grace"])
		sim.Run(3) -- beyond the 2 s grace period
		sim.Inject(alice, "R", oldFrame())
		sim.Step(2)
		golden("failed.previous.late", `{outcome(sim, alice)}|pings={pings}`, GOLD["failed.previous.late"])
	end)
end)

-- Combine the shared zero buffers and table fields in one string to compare their state
-- before and after the run.
local function zeroKeysState(): string
	local session, group = Plain.SessionKeys(), Plain.GroupKeys(1)
	local parts = {}
	for _, name in { "C2S_R", "C2S_U", "S2C_R", "S2C_U", "S2C_H", "IdsC2S", "IdsS2C" } do
		table.insert(parts, `{name}={hex(session[name])}`)
	end
	for _, name in { "G", "B", "V", "Perm" } do
		table.insert(parts, `{name}={hex(group[name])}`)
	end
	table.insert(parts, `Master={tostring(session.Master)}|Epoch={group.Epoch}`)
	table.insert(parts, `frozen={table.isfrozen(session)}/{table.isfrozen(group)}`)
	return table.concat(parts, ";")
end

describe("Off's shared zero keys (Wire/Plain)", function()
	it("are shared by every Off session and epoch and stay zero through an Off soak", function()
		local before = zeroKeysState()
		-- Master is nil and the epoch is 1, so look at the key buffers alone.
		local keys = string.match(before, "^(.-);Master=nil|Epoch=1") :: string
		expect(string.find(keys, "=0*[1-9a-f]")).toBeNil()
		local sim = track.Loopback(Bundle, { Mode = "Off", Players = 3 })
		local alice, bob, carol = sim.Players[1], sim.Players[2], sim.Players[3]
		local server = sim.ServerNet.Server
		local news, pings = 0, 0
		sim.As(bob).News.On(function()
			news += 1
		end)
		sim.Server.Ping.On(function()
			pings += 1
		end)
		for i = 1, 30 do
			sim.Server.News.FireAll(i % 200)
			sim.Server.Pos.FireAll(i)
			sim.As(bob).Ping.Fire(i % 200)
			sim.As(bob).Fly.Fire(i)
			sim.Step()
		end
		sim.Step(3)
		expect(news).toBe(30)
		expect(pings).toBe(30)
		-- Every session shares the session key table and the server uses the shared
		-- group table for its epoch.
		local shared = Plain.SessionKeys()
		for _, player in sim.Players do
			expect(Harness.Session(sim, player).Keys).toBe(shared)
			expect(Harness.Client(sim, player).Client.Keys).toBe(shared)
		end
		expect(Harness.Server(sim).GroupKey.Keys).toBe(Plain.GroupKeys(1))
		-- Try both garbage and forged records on every lane.
		for _, lane in { "R", "U", "B", "V", "H" } do
			sim.Inject(alice, lane, Harness.Noise(40, #lane))
			sim.Inject(alice, lane, buffer.create(0))
		end
		sim.Inject(alice, "R", sealLive(sim, alice, rekeyShaped(), "R"))
		sim.Inject(alice, "R", sealLive(sim, alice, rawEvent(9000, 1), "R"))
		sim.Step(3)
		-- Check the shared state through quarantine, the REHELLO and key change on
		-- Unquarantine, a server REHELLO, a departure and a late join.
		server.Flag(carol, "KeysHostile", "Critical")
		expect(server.IsQuarantined(carol)).toBe(true)
		server.Unquarantine(carol)
		Harness.StepUntil(sim, function()
			return Harness.Ready(sim, carol) and not server.IsQuarantined(carol)
		end, 600, "Ready after Unquarantine")
		require(Signet.Session.Server).Rehello(Harness.Server(sim), Harness.Session(sim, bob), 1)
		Harness.StepUntil(sim, function()
			return Harness.Ready(sim, bob)
		end, 600, "Ready after the REHELLO")
		sim.RemovePlayer(alice)
		local dave = sim.AddPlayer()
		expect(Harness.Ready(sim, dave)).toBe(true)
		sim.Server.News.FireAll(7)
		sim.As(dave).Ping.Fire(3)
		sim.Step(3)
		expect(news).toBe(31)
		expect(Harness.Session(sim, dave).Keys).toBe(shared)
		expect(Harness.Client(sim, dave).Client.Keys).toBe(shared)
		expect(zeroKeysState()).toBe(before)
	end)
end)
