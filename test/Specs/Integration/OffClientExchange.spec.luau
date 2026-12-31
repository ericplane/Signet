--!nonstrict
-- Only clients that need security should load the client exchange module.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local jest = JestGlobals.jest

-- Jest runs the wrapper once per module cache. Count the first require and let the real
-- ClientExchange load.
local exchangeModule = ReplicatedStorage.Packages.Signet.Security.ClientExchange
local exchangeRequires = 0
jest.mock(exchangeModule, function()
	exchangeRequires += 1
	return jest.requireActual(exchangeModule)
end)

local Harness = require(script.Parent.Harness)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local Net = Harness.Net
local MockNet = Harness.MockNet
local SignetTest = Harness.SignetTest
local Internal = Net._Internal
local Runtime = Internal.Runtime
local t = Net.T

local Bundle = Net.Define("IntegrationOffcClient", {
	Note = Net.ToClient(t.U16),
	Wave = Net.ToClient(t.U16, { Broadcast = "Always" }),
	Ping = Net.ToServer(t.U16),
	Level = Net.Value(t.U8, { Default = 3 }),
})

-- The digest records the length and two 32-bit polynomial hashes. Each product stays
-- below 2^40, so a double represents it exactly.
local function digest(b: buffer?): string
	if b == nil then
		return "nil"
	end
	local h1, h2 = 0, 7
	for i = 0, buffer.len(b) - 1 do
		local byte = buffer.readu8(b, i)
		h1 = (h1 * 31 + byte) % 4294967296
		h2 = (h2 * 131 + byte + 1) % 4294967296
	end
	return string.format("%d/%08x/%08x", buffer.len(b), h1, h2)
end

-- Record transport frames, keys and IDs for comparison with the golden handshake.
local function handshake(mode: string, config: any?): { string }
	local lines = {}
	local tick = 0
	local function cpu(): number
		-- Fixed ticks give key generation, exchange and load slices the same timing on
		-- every run.
		tick += 1e-6
		return tick
	end
	local wrapped = setmetatable({}, { __mode = "k" })
	local function counted(seams, side)
		if wrapped[seams] then
			return seams
		end
		wrapped[seams] = true
		seams.Clock.Cpu = cpu
		local transport = seams.Transport
		for _, name in { "FireClient", "FireAllClients", "FireServer" } do
			local fire = transport[name]
			if fire ~= nil then
				transport[name] = function(lane, ...)
					local parts = {}
					for i = 1, select("#", ...) do
						local value = select(i, ...)
						if typeof(value) == "buffer" then
							if side == "C" and lane == "H" then
								-- The self-test flags of a HELLO depend on the machine.
								local copy = buffer.create(buffer.len(value))
								buffer.copy(copy, 0, value)
								buffer.writeu8(copy, 2, 0)
								value = copy
							end
							table.insert(parts, digest(value))
						end
					end
					table.insert(lines, `{side} {name} {lane} {table.concat(parts, " ")}`)
					return fire(lane, ...)
				end
			end
		end
		return seams
	end
	local serverSeams, clientSeams = MockNet.ServerSeams, MockNet.ClientSeams
	MockNet.ServerSeams = function(net)
		return counted(serverSeams(net), "S")
	end
	MockNet.ClientSeams = function(net, player)
		return counted(clientSeams(net, player), "C")
	end
	local ok, problem = pcall(function()
		local sim = SignetTest.Loopback(Bundle, { Players = 1, Seed = 7, Manual = true, Mode = mode, Config = config })
		local player = sim.Players[1]
		local server, client = sim._ServerRuntime, sim._ClientRuntime(player)
		local mock = sim._MockNet
		local frames = nil
		for _ = 1, 600 do
			MockNet.Step(mock)
			local errors = MockNet.TakeErrors(mock)
			assert(errors[1] == nil, errors[1])
			if Runtime.IsReady(server, player) and Runtime.IsReady(client, nil) then
				frames = MockNet.Frame(mock)
				break
			end
		end
		table.insert(lines, `ready {tostring(frames)}`)
		local keys = client.Client.Keys
		for _, name in { "C2S_R", "C2S_U", "S2C_R", "S2C_U", "S2C_H", "IdsC2S", "IdsS2C", "Master" } do
			table.insert(lines, `key {name} {digest(keys[name])}`)
		end
		table.insert(lines, `key KManifest {digest(client.Client._P.KManifest)}`)
		local cg = client.GroupKey
		local ck = cg.Epochs[cg.Current].Keys
		local sk = server.GroupKey.Keys
		for _, name in { "G", "B", "V", "Perm" } do
			table.insert(lines, `group {cg.Current} {name} {digest(ck[name])} {digest(sk[name])}`)
		end
		table.insert(lines, `handshake {client.Client.HandshakeSeconds} {client.Client.Attempt}`)
		local seen = table.clone(lines)
		sim.Destroy()
		-- Exclude the last frame the server sends as it stops.
		lines = seen
	end)
	MockNet.ServerSeams, MockNet.ClientSeams = serverSeams, clientSeams
	if not ok then
		error(problem, 0)
	end
	return lines
end

-- Each handshake fixture records frame lengths and digests, including the tags on
-- signed frames.
local GOLDEN = {
	Integrity = {
		"C FireServer H 50/12466df8/561bca6b",
		"S FireClient H 121/cea72324/77f5ce1a",
		"C FireServer R 21/71835b8e/94486ee8",
		"S FireClient R 62/360bebd8/c77d922b",
		"ready 4",
		"key C2S_R 32/80a527d4/c210d097",
		"key C2S_U 32/3ac167d9/b597bb00",
		"key S2C_R 32/260ce80b/6b90173e",
		"key S2C_U 32/b789efae/078c49dd",
		"key S2C_H 32/e86932a5/f83c5c60",
		"key IdsC2S 16/1065a6a7/8ead11fe",
		"key IdsS2C 16/c2c2c57a/f1dbd385",
		"key Master nil",
		"key KManifest 32/f3a6903d/a22b449c",
		"group 1 G 32/4262693d/a1931634 32/4262693d/a1931634",
		"group 1 B 32/11200ade/7c1043a5 32/11200ade/7c1043a5",
		"group 1 V 32/6fb1512c/dc99384f 32/6fb1512c/dc99384f",
		"group 1 Perm 16/ee778457/802d78fa 16/ee778457/802d78fa",
		"handshake 0.03333333333333333 1",
	},
	-- Mode Off fills the REKEY key with zeros.
	Off = {
		"C FireServer H 50/6faa1824/b22b565f",
		"S FireClient H 117/f3ec6d19/a837ef6b",
		"C FireServer R 16/366c6159/40a42ae0",
		"S FireClient R 2/00000022/0001d649",
		"S FireClient R 55/8609d7a8/2765e8de",
		"ready 4",
		"key C2S_R 32/00000000/468f2cc7",
		"key C2S_U 32/00000000/468f2cc7",
		"key S2C_R 32/00000000/468f2cc7",
		"key S2C_U 32/00000000/468f2cc7",
		"key S2C_H 32/00000000/468f2cc7",
		"key IdsC2S 16/00000000/891c7a67",
		"key IdsS2C 16/00000000/891c7a67",
		"key Master nil",
		"key KManifest 32/00000000/468f2cc7",
		"group 1 G 32/00000000/468f2cc7 32/00000000/468f2cc7",
		"group 1 B 32/00000000/468f2cc7 32/00000000/468f2cc7",
		"group 1 V 32/00000000/468f2cc7 32/00000000/468f2cc7",
		"group 1 Perm 16/00000000/891c7a67 16/00000000/891c7a67",
		"handshake 0.03333333333333333 1",
	},
	PlainS2C = {
		"C FireServer H 50/12466df8/561bca6b",
		"S FireClient H 121/1f36e0df/706435dd",
		"C FireServer R 21/716a5fc9/8cd0740b",
		"S FireClient R 2/000002ad/0001e108",
		"S FireClient R 55/80904065/fd6d949b",
		"ready 4",
		"key C2S_R 32/5347ea1d/df628f20",
		"key C2S_U 32/237c6699/721373cc",
		-- Unsigned server data needs no keys on either data lane.
		"key S2C_R 0/00000000/00000007",
		"key S2C_U 0/00000000/00000007",
		"key S2C_H 32/2a6b5b67/d547f2be",
		"key IdsC2S 16/00e5c028/92747e03",
		"key IdsS2C 16/ee26c01e/71e3ffad",
		"key Master nil",
		"key KManifest 32/73bf56fe/771bea9d",
		"group 1 G 32/4262693d/a1931634 32/4262693d/a1931634",
		"group 1 B 32/11200ade/7c1043a5 32/11200ade/7c1043a5",
		"group 1 V 32/6fb1512c/dc99384f 32/6fb1512c/dc99384f",
		"group 1 Perm 16/ee778457/802d78fa 16/ee778457/802d78fa",
		"handshake 0.03333333333333333 1",
	},
}
local CASES = {
	{ "Integrity", "Integrity", { Profile = { ServerToClient = "Signed" } } },
	{ "Off", "Off", nil },
	-- Unsigned server frames use Mode Off framing even with crypto loaded.
	{ "PlainS2C", "Integrity", { Profile = { ServerToClient = "Unsigned" } } },
}

-- Check the require graph first, while Jest's module cache is fresh.
describe("who requires Security/ClientExchange", function()
	it("never a Mode Off client, never a server; an Integrity client, once", function()
		local off = SignetTest.Loopback(Bundle, { Players = 2, Mode = "Off" })
		for _, player in off.Players do
			expect(off._ClientRuntime(player).Crypto).toBeNil()
		end
		off.Destroy()
		expect(exchangeRequires).toBe(0)
		local serverOnly = SignetTest.Loopback(Bundle, { Players = 0 })
		expect(serverOnly._ServerRuntime.Crypto).never.toBeNil()
		serverOnly.Destroy()
		expect(exchangeRequires).toBe(0)
		-- Crypto state arrives after SessionClient.Init. Only SessionClient.Begin needs
		-- to load the exchange.
		local sim = SignetTest.Loopback(Bundle, { Players = 0, Manual = true })
		local seams = MockNet.ClientSeams(sim._MockNet, MockNet.AddPlayer(sim._MockNet, { LoadDelay = 0 }))
		local late = Runtime.New({
			Realm = "Client",
			Name = "Client",
			Default = false,
			Transport = seams.Transport,
			Clock = seams.Clock,
			Scheduler = seams.Scheduler,
			Entropy = seams.Entropy,
			Host = seams.Host,
		})
		Runtime.Register(late, Internal.BundleRecord(Bundle))
		local Signet = ReplicatedStorage.Packages.Signet
		local SessionClient = require(Signet.Session.Client)
		SessionClient.Init(late)
		require(Signet.Session.GroupKey).Init(late)
		require(Signet.Core.CryptoLink).Ensure(late)
		expect(exchangeRequires).toBe(0)
		SessionClient.Begin(late)
		expect(late.Client.Nonce).never.toBeNil()
		expect(exchangeRequires).toBe(1)
		pcall(SessionClient.Stop, late)
		sim.Destroy()
		local integrity = SignetTest.Loopback(Bundle, { Players = 2 })
		expect(integrity._ClientRuntime(integrity.Players[1]).Crypto).never.toBeNil()
		integrity.Destroy()
		expect(exchangeRequires).toBe(1)
	end)
end)

describe("the client keeps its recorded handshake bytes", function()
	for _, case in CASES do
		local name, mode, config = case[1], case[2], case[3]
		it(`{name}: Hello, Welcome, CONFIRM, the first REKEY, session and group keys`, function()
			local lines = handshake(mode, config)
			if #GOLDEN[name] == 0 then
				print(`GOLDEN {name} = \{\n\t"{table.concat(lines, '",\n\t"')}",\n}`)
			end
			expect(lines).toEqual(GOLDEN[name])
		end)
	end
end)

-- A stripped client can send a keyless Hello before it learns the server requires
-- signatures.
describe("a client without src/Security meets a server that signs", function()
	local Stripped = ReplicatedStorage.Packages.SignetStripped
	local SNet = require(Stripped)
	local SRuntime = SNet._Internal.Runtime
	local AT = "Security folder (ReplicatedStorage.Packages.SignetStripped.Security), which this copy does not have"
	local CLIENT_TEXT = `Signet: the server's Profile.Mode "Integrity" needs the {AT} (a Mode Off build).`
	local function mixed(net)
		local tt = net.T
		return net.Define("IntegrationOffcClientMixed", { Ping = net.ToServer(tt.U16), Note = net.ToClient(tt.U16) })
	end
	local StrippedMixed, FullMixed = mixed(SNet), mixed(Net)

	it('raises the error once, stops with OnRejected("Crypto") and sends no more Hellos', function()
		local sim = SignetTest.Loopback(FullMixed, { Players = 0, Manual = true, Conditions = { Latency = 0.05 } })
		local mock = sim._MockNet
		local player = MockNet.AddPlayer(mock, { LoadDelay = 0 })
		local seams = MockNet.ClientSeams(mock, player)
		local client = SRuntime.New({
			Realm = "Client",
			Name = "Client",
			Default = false,
			Transport = seams.Transport,
			Clock = seams.Clock,
			Scheduler = seams.Scheduler,
			Entropy = seams.Entropy,
			Host = seams.Host,
		})
		SRuntime.Register(client, SNet._Internal.BundleRecord(StrippedMixed))
		local rejected = {}
		client.Signals.Rejected:Connect(function(name)
			table.insert(rejected, name)
		end)
		SRuntime.Start(client)
		local errors, firesAtError = {}, nil
		-- At 60 frames a second, 900 steps allow 15 seconds for several Hello retries
		-- even with backoff.
		for _ = 1, 900 do
			MockNet.Step(mock)
			for _, e in MockNet.TakeErrors(mock) do
				table.insert(errors, e)
				firesAtError = firesAtError or MockNet.Stats(mock).FiresC2S
			end
		end
		expect(#errors).toBe(1)
		expect(errors[1]).toContain(CLIENT_TEXT)
		expect(MockNet.Stats(mock).FiresC2S).toBe(firesAtError)
		expect(client.Client.State).toBe("Rejected")
		expect(client.Client.Rejected).toBe("Crypto")
		expect(rejected).toEqual({ "Crypto" })
		expect(client.Crypto).toBeNil()
		expect(SRuntime.IsReady(client, nil)).toBe(false)
		expect(Runtime.IsReady(sim._ServerRuntime, player)).toBe(false)
		pcall(SRuntime.Stop, client)
		sim.Destroy()
	end)
end)
