--!nonstrict
-- A Mode Off runtime must work without requiring security-only modules.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local jest = JestGlobals.jest

local Signet = ReplicatedStorage.Packages.Signet
local OLD_FOLDER = "Crypto" -- alternate folder name in reference builds
local required: { string } = {}
local allowSecurity = false
local securityModules: { string } = {}
for _, module in Signet.Security:GetChildren() do
	if module:IsA("ModuleScript") then
		table.insert(securityModules, module.Name)
		jest.mock(module, function()
			table.insert(required, module.Name)
			if not allowSecurity then
				error(`src/Security/{module.Name} was required in Mode Off`, 0)
			end
			return jest.requireActual(module)
		end)
	end
end

local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local TestHost = require(script.Parent.Parent.Parent.Helpers.TestHost)
local describeLune = if TestHost.IsLune then describe else describe.skip
local Net = Harness.Net
local Internal = Harness.Internal
local Runtime = Internal.Runtime
local t = Net.T

local Bundle = Net.Define("OffRequireGraph", {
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

local Secret = Net.Define("OffRequireGraphSecret", {
	Peek = Net.ToClient(t.U8),
}, { Audience = "Granted" })

local track = Harness.Tracker()
afterEach(track.Cleanup)

local function collect(face): { any }
	local got = {}
	face.On(function(...)
		local n = select("#", ...)
		table.insert(got, if n == 1 then ... else { ... })
	end)
	return got
end

-- Neither realm needs crypto state or a single security module.
local function noSecurity(sim)
	expect(Harness.Server(sim).Crypto).toBeNil()
	for _, player in sim.Players do
		expect(Harness.Client(sim, player).Crypto).toBeNil()
	end
	expect(required).toEqual({})
	expect(require(Signet.Core.CryptoLink).Loaded()).toBe(false)
end

describe("a Mode Off sim never requires src/Security", function()
	it("mocks every module of the folder: 16 modules", function()
		table.sort(securityModules)
		expect(securityModules).toEqual({
			"Blake2sLazy",
			"Blake3Mac",
			"ChaChaBor",
			"ChaChaLazy",
			"ClientExchange",
			"Decoy",
			"Drbg",
			"Frame",
			"GroupKeys",
			"KeySchedule",
			"Poly1305",
			"Salt",
			"Select",
			"ServerExchange",
			"Tickets",
			"X25519",
		})
		-- The mocks cover only direct children, so a nested module could load
		-- unnoticed.
		for _, child in Signet.Security:GetDescendants() do
			expect(child.Parent).toBe(Signet.Security)
		end
		expect(Signet.Features:FindFirstChild("Tickets")).toBeNil()
		expect(Signet:FindFirstChild(OLD_FOLDER)).toBeNil()
	end)

	it("handshakes, then carries every lane both ways", function()
		local sim = track.Loopback(Bundle, { Mode = "Off", Players = 3 })
		local alice, bob = sim.Players[1], sim.Players[2]
		for _, player in sim.Players do
			expect(Harness.Ready(sim, player)).toBe(true)
			expect(Harness.Client(sim, player).Profile.Mode).toBe(Internal.Const.Mode.Off)
		end
		expect(Harness.Server(sim).Host.ServerMode(nil)).toBe("Off")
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
		expect(spots[#spots][2]).toBe(20) -- last Latest value from the client
		expect(notes[20]).toBe(20)
		expect(#ticks).toBe(20)
		expect(poses[#poses]).toBe(20)
		expect(#waves).toBe(20)
		expect(waves[20]).toBe(20)
		expect(#drifts).toBe(20)
		for _, player in sim.Players do
			expect(#sim.Violations(player)).toBe(0)
		end
		noSecurity(sim)
	end)

	it(
		"calls both ways, values with Delta, fragments, grants, rotation, quarantine and its re-key, joins and leaves",
		function()
			local sim = track.Loopback(Bundle, { Mode = "Off", Players = 2, Defines = { Secret } })
			local alice, bob = sim.Players[1], sim.Players[2]
			local server = sim.ServerNet.Server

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

			-- Include a Delta map alongside ordinary values and send fragments both
			-- ways.
			sim.Server.Level.Set(9)
			sim.Server.Stock.Set({ [1] = 10, [2] = 20 })
			sim.Step(2)
			sim.Server.Stock.Set({ [1] = 10, [2] = 21, [3] = 30 })
			sim.Step(2)
			expect(sim.As(bob).Level.Get()).toBe(9)
			expect(sim.As(bob).Stock.Get()).toEqual({ [1] = 10, [2] = 21, [3] = 30 })
			local ups, downs = collect(sim.Server.Up), collect(sim.As(bob).Down)
			sim.As(alice).Up.Fire(Harness.Noise(24000, 1))
			sim.Server.Down.Fire(bob, Harness.Noise(50000, 2))
			Harness.StepUntil(sim, function()
				return #ups == 1 and #downs == 1
			end, 300, "fragments")
			expect(buffer.len(ups[1][2])).toBe(24000)
			expect(buffer.len(downs[1])).toBe(50000)

			local peeks = collect(sim.AsOf(Secret, bob).Peek)
			server.Grant(bob, "OffRequireGraphSecret")
			sim.Step(2)
			sim.ServerOf(Secret).Peek.Fire(bob, 7)
			sim.Step(2)
			expect(peeks).toEqual({ 7 })
			server.Revoke(bob, "OffRequireGraphSecret")
			sim.Step(2)

			-- Mode Off keeps the epoch from the join. Broadcasts must still arrive
			-- after RotateGroupKey.
			local waves = collect(sim.As(alice).Wave)
			local epoch = Harness.Client(sim, alice).GroupKey.Current
			sim.Run(6)
			server.RotateGroupKey()
			for i = 1, 10 do
				sim.Server.Wave.FireAll(i)
				sim.Step()
			end
			sim.Step(2)
			expect(Harness.Client(sim, alice).GroupKey.Current).toBe(epoch)
			expect(#waves).toBe(10)

			-- Unquarantine sends REHELLO and negotiates keys again. Check that the
			-- player becomes ready and traffic resumes.
			local readies = {}
			server.OnReady(function(player, info)
				table.insert(readies, { player, info.Rekeyed })
			end)
			server.Flag(alice, "OffRequireGraph", "Critical")
			expect(server.IsQuarantined(alice)).toBe(true)
			server.Unquarantine(alice)
			Harness.StepUntil(sim, function()
				return #readies > 0 and Harness.Ready(sim, alice)
			end, 600, "Ready after Unquarantine")
			expect(readies[1][1]).toBe(alice)
			expect(readies[1][2]).toBe(true)
			local notes = collect(sim.As(alice).Note)
			sim.Server.Note.Fire(alice, 5)
			sim.Step(2)
			expect(notes).toEqual({ 5 })

			local carol = sim.AddPlayer()
			expect(Harness.Ready(sim, carol)).toBe(true)
			local carolNotes = collect(sim.As(carol).Note)
			sim.Server.Note.Fire(carol, 11)
			sim.Step(2)
			expect(carolNotes).toEqual({ 11 })
			sim.RemovePlayer(bob)
			sim.Step(2)
			expect(Runtime.Session(Harness.Server(sim), bob)).toBeNil()

			expect(sim.Stats().Definitions["OffRequireGraph.Ping"]).never.toBeNil()
			expect(sim.ClientNet(alice).Stats()).never.toBeNil()
			local kinds = {}
			for _, finding in require(Signet.Debug.Audit).Run(Harness.Server(sim), true) do
				kinds[finding.Kind] = true
			end
			expect(kinds.ModeOff).toBe(true)
			noSecurity(sim)
		end
	)

	it("serves a forged and an injected frame without the folder too", function()
		local sim = track.Loopback(Bundle, { Mode = "Off", Players = 1 })
		local alice = sim.Players[1]
		local pings = collect(sim.Server.Ping)
		sim.Forge(alice, "Ping", 77)
		sim.Step(2)
		expect(pings[1][2]).toBe(77)
		-- Even a malformed frame must count as a drop without loading crypto.
		sim.Inject(alice, "R", buffer.create(3))
		sim.Step()
		noSecurity(sim)
	end)

	it("stops cleanly: every runtime of the sim stops without the folder", function()
		local sim = track.Loopback(Bundle, { Mode = "Off", Players = 2 })
		local server = Harness.Server(sim)
		sim.Destroy()
		expect(server.State).toBe("Stopped")
		expect(required).toEqual({})
	end)
end)

describeLune("a server script that sends before SignetConfig is applied", function()
	it("starts the engine under SignetConfig's Off (Api.Prepare): neither side requires src/Security", function()
		local MockNet = require(ReplicatedStorage.DevPackages.SignetTest.MockNet)
		local config = Instance.new("ModuleScript")
		config.Name = "SignetConfig"
		config.Source = 'return { Profile = { Mode = "Off" } }'
		config.Parent = game:GetService("ServerScriptService")
		local mock = MockNet.New({ Seed = 31, FakePlayers = Internal.FakePlayers })
		local function runtime(seams, realm: string)
			local rt = Runtime.New({
				Realm = realm,
				Name = realm,
				Transport = seams.Transport,
				Clock = seams.Clock,
				Scheduler = seams.Scheduler,
				Entropy = seams.Entropy,
				Host = seams.Host,
			})
			Runtime.Register(rt, Internal.BundleRecord(Bundle))
			return rt
		end
		local server = runtime(MockNet.ServerSeams(mock), "Server")
		server._Prepare = Internal.Api.Prepare -- as installed by Api.Default
		local ok, problem = pcall(function()
			local faces = Internal.Faces.Build(server, Internal.BundleRecord(Bundle), "Server")
			-- The first send starts the engine before Api.Start.
			faces.Wave.FireAll(1)
			expect(server.Config.Profile.Mode).toBe("Off")
			Runtime.Start(server)
			local player = MockNet.AddPlayer(mock, { LoadDelay = 0 })
			local client = runtime(MockNet.ClientSeams(mock, player), "Client")
			Runtime.Start(client)
			for _ = 1, 300 do
				if Runtime.IsReady(client, nil) and Runtime.IsReady(server, player) then
					break
				end
				MockNet.Step(mock)
			end
			expect(Runtime.IsReady(client, nil)).toBe(true)
			expect(server.Crypto).toBeNil()
			expect(client.Crypto).toBeNil()
			Runtime.Stop(client)
		end)
		Runtime.Stop(server)
		MockNet.Destroy(mock)
		config:Destroy()
		assert(ok, problem)
		expect(required).toEqual({})
		expect(require(Signet.Core.CryptoLink).Loaded()).toBe(false)
	end)
end)

describe("what Mode Off still loads src/Security for", function()
	it("a server that declares a t.Ticket loads it with its engine; its clients never do", function()
		Net.Define("OffRequireGraphTickets", {
			Trade = Net.ToServer(t.Struct({ ticket = t.Ticket("OffRequireGraphTrade") })),
		})
		allowSecurity = true
		local sim = track.Loopback(Bundle, { Mode = "Off", Players = 1 })
		local alice = sim.Players[1]
		expect(Harness.Server(sim).Crypto).never.toBeNil()
		expect(Harness.Client(sim, alice).Crypto).toBeNil()
		expect(#required > 0).toBe(true)
		-- The first Issue loads Tickets, so the module must still be absent here.
		expect(table.find(required, "Tickets")).toBeNil()
		local ticket = sim.ServerNet.Server.Issue(alice, "OffRequireGraphTrade")
		expect(type(ticket)).toBe("string")
		expect(#ticket).toBe(8)
		expect(table.find(required, "Tickets")).never.toBeNil()
	end)
end)

-- An Actor's inert copy neither reads the profile nor signs frames, so it needs no
-- security modules.

describeLune("an Actor VM's copy", function()
	for _, realm in { "Server", "Client" } do
		it(`loads no Security module on the {realm} side, even when a script in the Actor reads Net.Stats`, function()
			if realm == "Client" then
				TestHost.Raw.SetRealm("Client", TestHost.AddPlayer({ UserId = 96 }))
			end
			TestHost.Raw.SetActor(true)
			local requireCopy, loaded = TestHost.Raw.NewRequireScope()
			local copy = requireCopy(Signet)
			local T = copy.T
			local bundle = copy.Define("OffRequireGraphActor", {
				Ping = copy.ToServer(T.U16),
				Note = copy.ToClient(T.U16),
			}, { Audience = "Everyone" })
			local _ = if realm == "Server" then bundle.Server else bundle.Client
			TestHost.Advance(1)
			local stats = copy.Stats()
			expect(stats.Realm).toBe(realm)
			local found = {}
			for _, module in Signet.Security:GetChildren() do
				if loaded(module) then
					table.insert(found, module.Name)
				end
			end
			expect(found).toEqual({})
			pcall(copy.Stop)
		end)
	end
end)

describeLune("a Security folder that is not there yet", function()
	it("is found once it arrives: CryptoLink.Present does not remember its absence", function()
		local link = TestHost.Raw.NewRequireScope()(Signet.Core.CryptoLink)
		local security = Signet.Security
		security.Parent = nil
		local absent = link.Present()
		security.Parent = Signet
		expect(absent).toBe(false)
		expect(link.Present()).toBe(true)
	end)
end)
