--!nonstrict
-- The stripped package exercises Mode Off with the security folder physically absent.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)

local TestHost = require(script.Parent.Parent.Parent.Helpers.TestHost)
local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach

local Stripped = ReplicatedStorage.Packages.SignetStripped
local Net = require(Stripped)
local SignetTest = require(ReplicatedStorage.DevPackages.Stripped.SignetTest)
local MockNet = require(ReplicatedStorage.DevPackages.Stripped.SignetTest.MockNet)
local Internal = Net._Internal
local Runtime = Internal.Runtime
local CryptoLink = require(Stripped.Core.CryptoLink)
local t = Net.T

-- The server needs the full package to run in Integrity mode against a stripped client.
local Full = require(ReplicatedStorage.Packages.Signet)
local FullTest = require(ReplicatedStorage.DevPackages.SignetTest)
local FullMockNet = require(ReplicatedStorage.DevPackages.SignetTest.MockNet)

local AT = "Security folder (ReplicatedStorage.Packages.SignetStripped.Security), which this copy does not have"
local FIX =
	'Restore it, or set Profile = { Mode = "Off" } in ServerScriptService.SignetConfig. Signet never falls back to Off.'
local SERVER_TEXT = `Signet: Profile.Mode "Integrity" needs the {AT} (a Mode Off build). {FIX}`
local CLIENT_TEXT = `Signet: the server's Profile.Mode "Integrity" needs the {AT} (a Mode Off build). {FIX}`
local TICKET_TEXT = `Signet: t.Ticket needs the {AT} (a Mode Off build): a ticket's random bytes and tag come from it. `
	.. "Restore it, or remove every t.Ticket and Net.Server.Issue."

local Bundle = Net.Define("OffStripped", {
	Ping = Net.ToServer(t.U16),
	Move = Net.ToServer(t.U16, { Delivery = "Unreliable" }),
	Spot = Net.ToServer(t.U16, { Delivery = "Latest" }),
	Note = Net.ToClient(t.U16),
	Tick = Net.ToClient(t.U16, { Delivery = "Unreliable" }),
	Pos = Net.ToClient(t.U16, { Delivery = "Latest" }),
	Wave = Net.ToClient(t.U16, { Broadcast = "Always" }),
	Drift = Net.ToClient(t.U16, { Delivery = "Unreliable" }),
	Up = Net.ToServer(t.Buffer(30000), { RateLimit = "Upload" }),
	Down = Net.ToClient(t.Buffer(60000)),
	Ask = Net.Call(t.U8, t.U8),
	Back = Net.CallClient(t.U8, t.U8),
	Level = Net.Value(t.U8, { Default = 3 }),
	Stock = Net.Value(t.Map(t.U8, t.U16, 64), { Delta = true }),
})

local MIXED = "OffStrippedMixed"
local function mixed(net)
	local tt = net.T
	return net.Define(MIXED, { Ping = net.ToServer(tt.U16), Note = net.ToClient(tt.U16) })
end
local StrippedMixed = mixed(Net)
local FullMixed = mixed(Full)

local sims, runtimes, mocks, instances = {}, {}, {}, {}
afterEach(function()
	for _, instance in instances do
		instance:Destroy()
	end
	table.clear(instances)
	for _, rt in runtimes do
		if rt.State ~= "Stopped" then
			pcall(Runtime.Stop, rt)
		end
	end
	for _, sim in sims do
		pcall(sim.Destroy)
	end
	for _, mock in mocks do
		pcall(MockNet.Destroy, mock)
	end
	table.clear(runtimes)
	table.clear(sims)
	table.clear(mocks)
end)

local function loopback(bundle, options)
	local sim = SignetTest.Loopback(bundle, options)
	table.insert(sims, sim)
	return sim
end

local function collect(face): { any }
	local got = {}
	face.On(function(...)
		local n = select("#", ...)
		table.insert(got, if n == 1 then ... else { ... })
	end)
	return got
end

local function noise(size: number, seed: number): buffer
	local b = buffer.create(size)
	local x = seed * 2654435761 % 4294967296
	for i = 0, size - 1 do
		x = (x * 1103515245 + 12345) % 2147483648
		buffer.writeu8(b, i, x // 65536 % 256)
	end
	return b
end

local function ready(sim, player): boolean
	return Runtime.IsReady(sim._ClientRuntime(player), nil) and Runtime.IsReady(sim._ServerRuntime, player)
end

local function stepUntil(sim, predicate, frames: number, what: string)
	for _ = 1, frames do
		if predicate() then
			return
		end
		sim.Step()
	end
	assert(predicate(), `not reached within {frames} frames: {what}`)
end

local function failsWith(text: string, fn, ...)
	local ok, err = pcall(fn, ...)
	expect(ok).toBe(false)
	expect(tostring(err)).toContain(text)
end

local function options(seams, realm: string, name: string, config: any?)
	return {
		Realm = realm,
		Name = name,
		Default = false,
		Config = config,
		Transport = seams.Transport,
		Clock = seams.Clock,
		Scheduler = seams.Scheduler,
		Entropy = seams.Entropy,
		Host = seams.Host,
	}
end

describe("the stripped package (what a Mode Off build ships)", function()
	it("has no Security folder and every other module", function()
		expect(Stripped:FindFirstChild("Security")).toBeNil()
		expect(Stripped.Features:FindFirstChild("Tickets")).toBeNil()
		expect(CryptoLink.Present()).toBe(false)
		local function modules(root): number
			local n = 0
			for _, d in root:GetDescendants() do
				if d:IsA("ModuleScript") then
					n += 1
				end
			end
			return n
		end
		local full = ReplicatedStorage.Packages.Signet
		expect(#full.Security:GetChildren()).toBe(16)
		expect(modules(Stripped)).toBe(modules(full) - 16)
	end)
end)

describe("Mode Off runs end to end without src/Security", function()
	it(
		"carries every delivery mode both ways, values with Delta, calls both ways and fragments (Studio host)",
		function()
			local sim = loopback(Bundle, { Mode = "Off", Players = 2 })
			local alice, bob = sim.Players[1], sim.Players[2]
			local server = sim._ServerRuntime
			expect(server.Studio).toBe(true)
			for _, player in sim.Players do
				expect(ready(sim, player)).toBe(true)
				expect(sim._ClientRuntime(player).Profile.Mode).toBe(Internal.Const.Mode.Off)
			end
			local pings, moves, spots = collect(sim.Server.Ping), collect(sim.Server.Move), collect(sim.Server.Spot)
			local notes, ticks = collect(sim.As(alice).Note), collect(sim.As(alice).Tick)
			local poses, waves, drifts = collect(sim.As(bob).Pos), collect(sim.As(bob).Wave), collect(sim.As(bob).Drift)
			for i = 1, 20 do
				sim.As(alice).Ping.Fire(i)
				sim.As(alice).Move.Fire(i)
				sim.As(alice).Spot.Fire(i)
				sim.Server.Note.Fire(alice, i)
				sim.Server.Tick.Fire(alice, i)
				sim.Server.Pos.Fire(bob, i)
				sim.Server.Wave.FireAll(i)
				sim.Server.Drift.FireAll(i)
				sim.Step()
			end
			sim.Step(2)
			expect(#pings).toBe(20)
			expect(pings[20][2]).toBe(20)
			expect(#moves).toBe(20)
			expect(#spots > 0).toBe(true)
			expect(spots[#spots][1]).toBe(alice)
			expect(spots[#spots][2]).toBe(20) -- last Latest value from the client
			expect(notes[20]).toBe(20)
			expect(#ticks).toBe(20)
			expect(poses[#poses]).toBe(20)
			expect(#waves).toBe(20)
			expect(#drifts).toBe(20)

			sim.Server.Ask.Handle(function(_, v)
				return v + 1
			end)
			sim.As(alice).Back.Handle(function(v)
				return v * 2
			end)
			expect(sim.Await(function()
				return sim.As(alice).Ask.Invoke(41)
			end)).toBe(42)
			expect(sim.Await(function()
				return sim.Server.Back.Invoke(alice, 21)
			end)).toBe(42)

			-- Include a Delta map alongside ordinary values.
			sim.Server.Level.Set(9)
			sim.Server.Stock.Set({ [1] = 10, [2] = 20 })
			sim.Step(2)
			sim.Server.Stock.Set({ [1] = 10, [2] = 21, [3] = 30 })
			sim.Step(2)
			expect(sim.As(bob).Level.Get()).toBe(9)
			expect(sim.As(bob).Stock.Get()).toEqual({ [1] = 10, [2] = 21, [3] = 30 })

			-- Sending 24 KB up and 50 KB down forces fragmentation in both directions.
			local ups, downs = collect(sim.Server.Up), collect(sim.As(bob).Down)
			local up, down = noise(24000, 1), noise(50000, 2)
			sim.As(alice).Up.Fire(up)
			sim.Server.Down.Fire(bob, down)
			stepUntil(sim, function()
				return #ups == 1 and #downs == 1
			end, 300, "fragments")
			expect(buffer.tostring(ups[1][2])).toBe(buffer.tostring(up))
			expect(buffer.tostring(downs[1])).toBe(buffer.tostring(down))

			for _, player in sim.Players do
				expect(#sim.Violations(player)).toBe(0)
				expect(sim._ClientRuntime(player).Crypto).toBeNil()
			end
			expect(server.Crypto).toBeNil()
			expect(CryptoLink.Loaded()).toBe(false)
		end
	)

	it("takes a late joiner, lets a player leave, and quarantines a hostile client", function()
		local sim = loopback(Bundle, { Mode = "Off", Players = 2 })
		local alice, bob = sim.Players[1], sim.Players[2]
		local carol = sim.AddPlayer()
		expect(ready(sim, carol)).toBe(true)
		local carolNotes = collect(sim.As(carol).Note)
		sim.Server.Note.Fire(carol, 11)
		sim.Step(2)
		expect(carolNotes).toEqual({ 11 })
		sim.RemovePlayer(bob)
		sim.Step(2)
		expect(Runtime.Session(sim._ServerRuntime, bob)).toBeNil()

		-- Send garbage on every client lane until the gate quarantines Alice.
		local server = sim.ServerNet.Server
		for i = 1, 40 do
			if server.IsQuarantined(alice) then
				break
			end
			sim.Inject(alice, if i % 2 == 0 then "R" else "U", noise(1 + i * 7 % 200, i))
			sim.Step()
		end
		expect(server.IsQuarantined(alice)).toBe(true)
		expect(#sim.Violations(alice) > 0).toBe(true)
		-- Quarantining Alice must leave the server and the other client able to
		-- exchange events.
		sim.Server.Note.Fire(carol, 12)
		sim.Step(2)
		expect(carolNotes).toEqual({ 11, 12 })
		expect(server.IsQuarantined(carol)).toBe(false)
	end)

	it("reports ModeOff in Net.Debug.Audit", function()
		local sim = loopback(Bundle, { Mode = "Off", Players = 1 })
		local kinds = {}
		for _, finding in require(Stripped.Debug.Audit).Run(sim._ServerRuntime, true) do
			kinds[finding.Kind] = true
		end
		expect(kinds.ModeOff).toBe(true)
		expect(sim.ServerNet.Debug.Audit()).never.toBeNil()
	end)

	it("starts on a published server with AllowOffLive, still logging OFF_MODE_PUBLISHED", function()
		local logs = {}
		local connection = Net.OnLog(function(record)
			table.insert(logs, record)
		end)
		local mock = MockNet.New({ Seed = 7, FakePlayers = Internal.FakePlayers })
		table.insert(mocks, mock)
		local seams = MockNet.ServerSeams(mock)
		seams.Host.IsLive = true
		seams.Host.IsStudio = false
		local server =
			Runtime.New(options(seams, "Server", "Server", { Profile = { Mode = "Off", AllowOffLive = true } }))
		table.insert(runtimes, server)
		local record = Internal.BundleRecord(StrippedMixed)
		Runtime.Register(server, record)
		Runtime.Start(server)
		expect(server.Studio).toBe(false)
		expect(server.Profile.Mode).toBe(Internal.Const.Mode.Off)
		local player = MockNet.AddPlayer(mock, { LoadDelay = 0 })
		local client = Runtime.New(options(MockNet.ClientSeams(mock, player), "Client", "Client"))
		table.insert(runtimes, client)
		Runtime.Register(client, record)
		Runtime.Start(client)
		for _ = 1, 120 do
			MockNet.Step(mock)
			if Runtime.IsReady(client, nil) and Runtime.IsReady(server, player) then
				break
			end
		end
		expect(MockNet.TakeErrors(mock)).toEqual({})
		expect(Runtime.IsReady(client, nil)).toBe(true)
		local serverFaces = Internal.Faces.Build(server, record, "Server")
		local clientFaces = Internal.Faces.Build(client, record, "Client")
		local pings, notes = collect(serverFaces.Ping), collect(clientFaces.Note)
		clientFaces.Ping.Fire(5)
		serverFaces.Note.Fire(player, 6)
		for _ = 1, 4 do
			MockNet.Step(mock)
		end
		connection:Disconnect()
		expect(pings[1][2]).toBe(5)
		expect(notes).toEqual({ 6 })
		local published = 0
		for _, entry in logs do
			if entry.Code == "OFF_MODE_PUBLISHED" then
				published += 1
			end
		end
		expect(published).toBe(1)
		expect(server.Crypto).toBeNil()
		expect(client.Crypto).toBeNil()
	end)

	it("starts a client that has not heard the server's mode yet keyless, and it plays Off", function()
		local sim = loopback(Bundle, { Mode = "Off", Players = 2, Conditions = { Latency = 0.05 } })
		local alice = sim.Players[1]
		expect(ready(sim, alice)).toBe(true)
		local notes = collect(sim.As(alice).Note)
		sim.Server.Note.Fire(alice, 3)
		stepUntil(sim, function()
			return #notes == 1
		end, 60, "a note")
		expect(sim._ClientRuntime(alice).Crypto).toBeNil()
	end)
end)

-- Run preload on a simulation thread to reproduce Boot's startup order.
local function apiStart(mock, rt, config): (boolean, string?)
	if config ~= nil then
		expect(Runtime.Configure(rt, config)).toBeNil()
	end
	local done, problem = false, nil
	MockNet.Spawn(mock, function()
		local ok, err = pcall(function()
			Runtime.Preload(rt, function()
				return rt.State == "Created"
			end)
			Runtime.Start(rt)
		end)
		done, problem = ok, if ok then nil else tostring(err)
	end)
	for _ = 1, 600 do
		if done or problem ~= nil then
			break
		end
		MockNet.Step(mock)
	end
	return done, problem
end

describe("Mode Off through Runtime.Preload without src/Security (Api.Start's order)", function()
	it("boots a Studio server and a client, handshakes and carries traffic both ways", function()
		local mock = MockNet.New({ Seed = 3, FakePlayers = Internal.FakePlayers })
		table.insert(mocks, mock)
		local record = Internal.BundleRecord(StrippedMixed)
		local server = Runtime.New(options(MockNet.ServerSeams(mock), "Server", "Server"))
		table.insert(runtimes, server)
		Runtime.Register(server, record)
		expect(apiStart(mock, server, { Profile = { Mode = "Off" } })).toBe(true)
		local player = MockNet.AddPlayer(mock, { LoadDelay = 0 })
		local client = Runtime.New(options(MockNet.ClientSeams(mock, player), "Client", "Client"))
		table.insert(runtimes, client)
		Runtime.Register(client, record)
		expect(apiStart(mock, client, nil)).toBe(true)
		for _ = 1, 300 do
			if Runtime.IsReady(client, nil) and Runtime.IsReady(server, player) then
				break
			end
			MockNet.Step(mock)
		end
		expect(Runtime.IsReady(client, nil)).toBe(true)
		local serverFaces = Internal.Faces.Build(server, record, "Server")
		local clientFaces = Internal.Faces.Build(client, record, "Client")
		local pings, notes = collect(serverFaces.Ping), collect(clientFaces.Note)
		clientFaces.Ping.Fire(7)
		serverFaces.Note.Fire(player, 8)
		for _ = 1, 4 do
			MockNet.Step(mock)
		end
		expect(pings[1][2]).toBe(7)
		expect(notes).toEqual({ 8 })
		expect(MockNet.TakeErrors(mock)).toEqual({})
		expect(server.Crypto).toBeNil()
		expect(client.Crypto).toBeNil()
	end)

	it("fails a server in Integrity (the default config) in Preload or Start, before it publishes or fires", function()
		local mock = MockNet.New({ Seed = 4, FakePlayers = Internal.FakePlayers })
		table.insert(mocks, mock)
		local seams = MockNet.ServerSeams(mock)
		local server = Runtime.New(options(seams, "Server", "Server"))
		table.insert(runtimes, server)
		Runtime.Register(server, Internal.BundleRecord(StrippedMixed))
		local done, problem = apiStart(mock, server, nil)
		expect(done).toBe(false)
		expect(problem).toContain(SERVER_TEXT)
		expect(server.State).never.toBe("Started")
		expect(seams.Host.ServerMode(nil)).never.toBe("Off")
		expect(MockNet.Stats(mock).FiresS2C).toBe(0)
	end)
end)

-- Install SignetConfig in ServerScriptService as a game does and remove it after the
-- test.
local function signetConfig(source: string)
	local module = Instance.new("ModuleScript")
	module.Name = "SignetConfig"
	module.Source = source
	module.Parent = game:GetService("ServerScriptService")
	table.insert(instances, module)
end

-- A send from a script can start the engine before Boot calls Start.
local function earlyServer(seed: number)
	local mock = MockNet.New({ Seed = seed, FakePlayers = Internal.FakePlayers })
	table.insert(mocks, mock)
	local seams = MockNet.ServerSeams(mock)
	local server = Runtime.New(options(seams, "Server", "Server"))
	table.insert(runtimes, server)
	server._Prepare = Internal.Api.Prepare
	local record = Internal.BundleRecord(StrippedMixed)
	Runtime.Register(server, record)
	return mock, seams, server, record, Internal.Faces.Build(server, record, "Server")
end

describe("a server script that sends before SignetConfig is applied (Api.Prepare)", function()
	-- Studio restricts writes to a script's source to plugins.
	(if TestHost.IsLune then it else it.skip)(
		"applies SignetConfig's Off first: the send works, the server starts in Off and a client plays",
		function()
			signetConfig('return { Profile = { Mode = "Off" } }')
			local mock, _, server, record, faces = earlyServer(31)
			-- The first send starts the engine before Api.Start.
			faces.Note.FireAll(1)
			expect(server._Prepare).toBeNil()
			expect(server.Config.Profile.Mode).toBe("Off")
			-- Starting in Api.Start order must leave SignetConfig applied only once.
			expect(apiStart(mock, server, nil)).toBe(true)
			expect(server.State).toBe("Started")
			expect(server.Profile.Mode).toBe(Internal.Const.Mode.Off)
			local player = MockNet.AddPlayer(mock, { LoadDelay = 0 })
			local client = Runtime.New(options(MockNet.ClientSeams(mock, player), "Client", "Client"))
			table.insert(runtimes, client)
			Runtime.Register(client, record)
			expect(apiStart(mock, client, nil)).toBe(true)
			for _ = 1, 300 do
				if Runtime.IsReady(client, nil) and Runtime.IsReady(server, player) then
					break
				end
				MockNet.Step(mock)
			end
			expect(Runtime.IsReady(client, nil)).toBe(true)
			local notes = collect(Internal.Faces.Build(client, record, "Client").Note)
			faces.Note.Fire(player, 2)
			for _ = 1, 4 do
				MockNet.Step(mock)
			end
			expect(notes).toEqual({ 2 })
			expect(MockNet.TakeErrors(mock)).toEqual({})
			expect(server.Crypto).toBeNil()
			expect(client.Crypto).toBeNil()
		end
	)

	it("without SignetConfig (Integrity): the early send names the missing folder, and so does the start", function()
		local mock, seams, server, _, faces = earlyServer(32)
		failsWith(SERVER_TEXT, faces.Note.FireAll, 1)
		local done, problem = apiStart(mock, server, nil)
		expect(done).toBe(false)
		expect(problem).toContain(SERVER_TEXT)
		expect(server.State).never.toBe("Started")
		expect(seams.Host.ServerMode(nil)).toBeNil()
		for _ = 1, 30 do
			MockNet.Step(mock)
		end
		expect(MockNet.Stats(mock).FiresS2C).toBe(0)
	end)
end)

describe("edit mode without src/Security (stories, plugins)", function()
	-- RunService:IsServer() holds in edit mode, where the default profile is Integrity.
	local function editMode(seed: number)
		local mock = MockNet.New({ Seed = seed, FakePlayers = Internal.FakePlayers })
		table.insert(mocks, mock)
		local seams = MockNet.ServerSeams(mock)
		seams.Host.IsRunning = false
		local rt = Runtime.New(options(seams, "Server", "Server"))
		table.insert(runtimes, rt)
		expect(rt.EditMode).toBe(true)
		local record = Internal.BundleRecord(StrippedMixed)
		Runtime.Register(rt, record)
		return rt, Internal.Faces.Build(rt, record, "Server"), Internal.Faces.Build(rt, record, "Client")
	end

	it("stays inert and keyless: Fire, FireAll, Stats, Configure, SignetTest.Emit and SignetTest.Mock", function()
		local rt, server, client = editMode(41)
		client.Ping.Fire(5)
		server.Note.FireAll(6)
		expect(Runtime.Stats(rt)).never.toBeNil()
		-- The engine is running, so changing a debug option must leave the profile in
		-- Integrity mode.
		Internal.Api.Build(rt).Configure({ Debug = { ProfileDetail = false } })
		local _, _, story = editMode(42)
		local notes = collect(story.Note)
		SignetTest.Emit(story.Note, 7)
		expect(#notes).toBe(1)
		expect(notes[1][2]).toBe(7)
		local _, _, mocked = editMode(43)
		SignetTest.Mock(mocked, {}).Ping.Fire(8)
		expect(rt.Crypto).toBeNil()
		expect(CryptoLink.Loaded()).toBe(false)
	end)
end)

describe("a mode that needs src/Security fails at start-up and never falls back to Off", function()
	it("pins the error texts", function()
		expect(CryptoLink.Missing()).toBe(SERVER_TEXT)
		expect(CryptoLink.Missing({ Realm = "Client" })).toBe(CLIENT_TEXT)
		expect(CryptoLink.Missing(nil, true)).toBe(TICKET_TEXT)
		expect(CryptoLink.Missing({ Realm = "Server", Config = { Profile = { Mode = "Off" } } })).toBe(TICKET_TEXT)
		expect(CryptoLink.Missing({ Realm = "Server", Config = { Profile = { Mode = "Integrity" } } })).toBe(
			SERVER_TEXT
		)
	end)

	it("the default config (Integrity): the server fails before it publishes or sends anything", function()
		failsWith(SERVER_TEXT, SignetTest.Loopback, Bundle, { Players = 1 })
		local mock = MockNet.New({ Seed = 7, FakePlayers = Internal.FakePlayers })
		table.insert(mocks, mock)
		local seams = MockNet.ServerSeams(mock)
		local server = Runtime.New(options(seams, "Server", "Server", nil))
		table.insert(runtimes, server)
		Runtime.Register(server, Internal.BundleRecord(StrippedMixed))
		failsWith(SERVER_TEXT, Runtime.Start, server)
		expect(server.State).never.toBe("Started")
		expect(seams.Host.ServerMode(nil)).toBeNil()
		expect(server.Profile.Mode).never.toBe(Internal.Const.Mode.Off)
		for _ = 1, 30 do
			MockNet.Step(mock)
		end
		local stats = MockNet.Stats(mock)
		expect(stats.FiresS2C).toBe(0)
		expect(stats.FiresC2S).toBe(0)
	end)

	it("Configure to Integrity", function()
		local sim = loopback(Bundle, { Mode = "Off", Players = 0, Manual = true })
		failsWith(SERVER_TEXT, sim.ServerNet.Configure, { Profile = { Mode = "Integrity" } })
		local server = sim._ServerRuntime
		expect(server.Config.Profile.Mode).toBe("Off")
		expect(server.Crypto).toBeNil()
		-- A fresh runtime must refuse Integrity at Configure even before Start.
		local mock = MockNet.New({ Seed = 9, FakePlayers = Internal.FakePlayers })
		table.insert(mocks, mock)
		local fresh =
			Runtime.New(options(MockNet.ServerSeams(mock), "Server", "Server", { Profile = { Mode = "Off" } }))
		table.insert(runtimes, fresh)
		failsWith(SERVER_TEXT, Internal.Api.Build(fresh).Configure, { Profile = { Mode = "Integrity" } })
		expect(fresh.Config.Profile.Mode).toBe("Off")
		expect(fresh.State).toBe("Created")
		expect(MockNet.Stats(mock).FiresS2C).toBe(0)
	end)

	it("a client told its server runs Integrity fails before its Hello", function()
		local sim = FullTest.Loopback(FullMixed, { Players = 0, Manual = true })
		table.insert(sims, sim)
		local mock = sim._MockNet
		expect(sim._ServerRuntime.Host.ServerMode(nil)).toBe("Integrity")
		local player = FullMockNet.AddPlayer(mock, { LoadDelay = 0 })
		local client = Runtime.New(options(FullMockNet.ClientSeams(mock, player), "Client", "Client"))
		table.insert(runtimes, client)
		Runtime.Register(client, Internal.BundleRecord(StrippedMixed))
		local before = FullMockNet.Stats(mock).FiresC2S
		failsWith(CLIENT_TEXT, Runtime.Start, client)
		for _ = 1, 60 do
			FullMockNet.Step(mock)
		end
		expect(FullMockNet.Stats(mock).FiresC2S).toBe(before)
		expect(Runtime.IsReady(client, nil)).toBe(false)
		expect(client.Crypto).toBeNil()
	end)

	it("a client not told the mode yet stops at the first Welcome that signs: no Ready, never Off", function()
		local sim = FullTest.Loopback(FullMixed, { Players = 0, Manual = true, Conditions = { Latency = 0.05 } })
		table.insert(sims, sim)
		local mock = sim._MockNet
		local player = FullMockNet.AddPlayer(mock, { LoadDelay = 0 })
		local client = Runtime.New(options(FullMockNet.ClientSeams(mock, player), "Client", "Client"))
		table.insert(runtimes, client)
		Runtime.Register(client, Internal.BundleRecord(StrippedMixed))
		Runtime.Start(client)
		local errors = {}
		for _ = 1, 180 do
			FullMockNet.Step(mock)
			for _, e in FullMockNet.TakeErrors(mock) do
				table.insert(errors, e)
			end
		end
		expect(#errors > 0).toBe(true)
		expect(errors[1]).toContain(CLIENT_TEXT)
		expect(Runtime.IsReady(client, nil)).toBe(false)
		expect(Runtime.IsReady(sim._ServerRuntime, player)).toBe(false)
		expect(client.Client.State).never.toBe("Ready")
		expect(client.Crypto).toBeNil()
	end)

	it("t.Ticket (last: the declaration stays for the rest of this file)", function()
		-- Issue must fail even before the stripped package declares a t.Ticket.
		local sim = loopback(Bundle, { Mode = "Off", Players = 1 })
		failsWith(TICKET_TEXT, sim.ServerNet.Server.Issue, sim.Players[1], "OffStrippedTrade")
		failsWith(TICKET_TEXT, sim.ServerNet.Server.Void, "12345678")
		-- With a declared t.Ticket the stripped server must fail at startup even in
		-- Mode Off.
		Net.Define("OffStrippedTickets", {
			Trade = Net.ToServer(t.Struct({ ticket = t.Ticket("OffStrippedTrade") })),
		})
		failsWith(TICKET_TEXT, SignetTest.Loopback, Bundle, { Mode = "Off", Players = 1 })
		local mock = MockNet.New({ Seed = 7, FakePlayers = Internal.FakePlayers })
		table.insert(mocks, mock)
		local seams = MockNet.ServerSeams(mock)
		local server = Runtime.New(options(seams, "Server", "Server", { Profile = { Mode = "Off" } }))
		table.insert(runtimes, server)
		Runtime.Register(server, Internal.BundleRecord(StrippedMixed))
		failsWith(TICKET_TEXT, Runtime.Start, server)
		expect(server.State).never.toBe("Started")
		expect(seams.Host.ServerMode(nil)).toBeNil()
		for _ = 1, 10 do
			MockNet.Step(mock)
		end
		expect(MockNet.Stats(mock).FiresS2C).toBe(0)
	end)
end)
