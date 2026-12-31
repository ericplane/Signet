--!nonstrict
-- Starting both realms in production order lets the client see the mode the server
-- publishes during preload.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local jest = JestGlobals.jest

local Signet = ReplicatedStorage.Packages.Signet
local required: { string } = {}
local allowCrypto = false
for _, module in Signet.Security:GetChildren() do
	if module:IsA("ModuleScript") then
		jest.mock(module, function()
			table.insert(required, module.Name)
			if not allowCrypto then
				error(`src/Security/{module.Name} was required in Mode Off`, 0)
			end
			return jest.requireActual(module)
		end)
	end
end

local Harness = require(script.Parent.Harness)
local CryptoLink = require(Signet.Core.CryptoLink)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local Internal = Harness.Internal
local Runtime = Internal.Runtime
local MockNet = Harness.MockNet
local t = Net.T

local Bundle = Net.Define("OffBoot", {
	Ping = Net.ToServer(t.U16),
	Note = Net.ToClient(t.U16),
	Wave = Net.ToClient(t.U16, { Broadcast = "Always" }),
})
local record = Internal.BundleRecord(Bundle)

local FRAMES = 600
local full = { Runtime = Runtime, Internal = Internal, Record = record, CryptoLink = CryptoLink }

-- A fresh copy without the crypto folder gives the stripped Mode Off build its own
-- modules and engine state with the same definitions.
local function stripped()
	local copy = Signet:Clone()
	copy.Name = "SignetStripped"
	copy:FindFirstChild("Security"):Destroy()
	copy.Parent = Signet.Parent
	local net = require(copy)
	local u16 = net.T.U16
	local bundle = net.Define("OffBoot", {
		Ping = net.ToServer(u16),
		Note = net.ToClient(u16),
		Wave = net.ToClient(u16, { Broadcast = "Always" }),
	})
	local internal = net._Internal
	return {
		Copy = copy,
		Runtime = internal.Runtime,
		Internal = internal,
		Record = internal.BundleRecord(bundle),
		CryptoLink = require(copy.Core.CryptoLink),
	}
end

local boots = {}
local copies = {}
afterEach(function()
	for _, boot in boots do
		for _, rt in boot.Clients do
			if rt.State ~= "Stopped" then
				boot.ClientPkg[rt].Runtime.Stop(rt)
			end
		end
		if boot.Server.State ~= "Stopped" then
			boot.Pkg.Runtime.Stop(boot.Server)
		end
		MockNet.Destroy(boot.Mock)
	end
	table.clear(boots)
	for _, copy in copies do
		copy:Destroy()
	end
	table.clear(copies)
end)

local function options(seams, realm: string, name: string)
	return {
		Realm = realm,
		Name = name,
		Default = false,
		Transport = seams.Transport,
		Clock = seams.Clock,
		Scheduler = seams.Scheduler,
		Entropy = seams.Entropy,
		Host = seams.Host,
	}
end

local function step(mock)
	MockNet.Step(mock)
	local errors = MockNet.TakeErrors(mock)
	if errors[1] ~= nil then
		error(errors[1], 0)
	end
end

-- Run preload on a simulation thread so it can yield between module loads.
local function start(mock, rt, config, pkg): (number, string?)
	local runtime = (pkg or full).Runtime
	if config ~= nil then
		expect(runtime.Configure(rt, config)).toBeNil()
	end
	local started, published = false, nil
	MockNet.Spawn(mock, function()
		runtime.Preload(rt, function()
			return rt.State == "Created"
		end)
		if rt.Realm == "Server" then
			published = rt.Host.ServerMode(nil)
		end
		runtime.Start(rt)
		started = true
	end)
	for frame = 0, FRAMES do
		if started then
			return frame, published
		end
		step(mock)
	end
	error(`{rt.Name} did not start within {FRAMES} frames`, 0)
end

-- The server registers the define before configuration or startup. By default it uses
-- the full package.
local function server(pkg)
	pkg = pkg or full
	local internal = pkg.Internal
	local mock = MockNet.New({
		Seed = 1,
		FakePlayers = internal.FakePlayers,
		Blake3 = internal.Platform.Roblox.Blake3(),
	})
	local rt = pkg.Runtime.New(options(MockNet.ServerSeams(mock), "Server", "Server"))
	pkg.Runtime.Register(rt, pkg.Record)
	local b = {
		Mock = mock,
		Server = rt,
		Clients = {},
		ClientPkg = {},
		Pkg = pkg,
		Faces = internal.Faces.Build(rt, pkg.Record, "Server"),
	}
	table.insert(boots, b)
	return b
end

local function boot(pkg)
	local b = server(pkg)
	local frames, published = start(b.Mock, b.Server, { Profile = { Mode = "Off" } }, b.Pkg)
	b.ServerFrames, b.Published = frames, published
	return b
end

-- The client registers the define without starting. It shares the server's package by
-- default. A separate copy simulates a fresh client VM.
local function newClient(b, edit: ((any) -> ())?, pkg)
	pkg = pkg or b.Pkg
	local player = MockNet.AddPlayer(b.Mock, { LoadDelay = 0 })
	local rt = pkg.Runtime.New(options(MockNet.ClientSeams(b.Mock, player), "Client", "Client:" .. player.Name))
	pkg.Runtime.Register(rt, pkg.Record)
	table.insert(b.Clients, rt)
	b.ClientPkg[rt] = pkg
	if edit ~= nil then
		edit(rt)
	end
	return player, rt
end

local function join(b, edit: ((any) -> ())?, pkg)
	local player, rt = newClient(b, edit, pkg)
	local runtime = b.ClientPkg[rt].Runtime
	start(b.Mock, rt, nil, b.ClientPkg[rt])
	for _ = 1, FRAMES do
		if runtime.IsReady(rt, nil) and b.Pkg.Runtime.IsReady(b.Server, player) then
			return player, rt
		end
		step(b.Mock)
	end
	error(`handshake did not complete within {FRAMES} frames`, 0)
end

local function flows(b, player, client)
	local pkg = b.ClientPkg[client]
	local faces = pkg.Internal.Faces.Build(client, pkg.Record, "Client")
	local pings, notes, waves = {}, {}, {}
	b.Faces.Ping.On(function(p, v)
		if p == player then
			table.insert(pings, v)
		end
	end)
	faces.Note.On(function(v)
		table.insert(notes, v)
	end)
	faces.Wave.On(function(v)
		table.insert(waves, v)
	end)
	faces.Ping.Fire(4)
	b.Faces.Note.Fire(player, 5)
	b.Faces.Wave.FireAll(6)
	for _ = 1, 4 do
		step(b.Mock)
	end
	expect(pings).toEqual({ 4 })
	expect(notes).toEqual({ 5 })
	expect(waves).toEqual({ 6 })
end

describe("Mode Off through Runtime.Preload (Api.Start's order)", function()
	it("boots the server and a client, handshakes and carries traffic without requiring src/Security", function()
		local b = boot()
		-- Preload yields between modules, so a positive frame count shows that it walks
		-- the engine's modules.
		expect(b.ServerFrames > 0).toBe(true)
		expect(b.Published).toBe("Off") -- published during Preload, before Start
		local player, client = join(b)
		expect(b.Server.Crypto).toBeNil()
		expect(client.Crypto).toBeNil()
		expect(client.Profile.Mode).toBe(Internal.Const.Mode.Off)
		flows(b, player, client)
		local _, other = join(b)
		expect(other.Crypto).toBeNil()
		expect(required).toEqual({})
		expect(CryptoLink.Loaded()).toBe(false)
	end)

	it("a client whose Preload read no mode but whose engine start read Off loads crypto, uses none", function()
		allowCrypto = true
		local b = boot()
		expect(CryptoLink.Loaded()).toBe(false)
		local reads = 0
		local player, client = join(b, function(rt)
			local read = rt.Host.ServerMode
			rt.Host.ServerMode = function(value)
				reads += 1
				if reads == 1 then
					return nil -- mode attribute still in transit during Preload
				end
				return read(value)
			end
		end)
		expect(reads >= 2).toBe(true)
		expect(CryptoLink.Loaded()).toBe(true)
		expect(client.Crypto).toBeNil()
		expect(b.Server.Crypto).toBeNil()
		expect(client.Profile.Mode).toBe(Internal.Const.Mode.Off)
		flows(b, player, client)
	end)
end)

-- Run Preload on a simulation thread and wait for it to finish. A nil result means it
-- returned without an error.
local function preloadError(b, rt): string?
	local done, ok, err = false, nil, nil
	local pkg = if rt == b.Server then b.Pkg else b.ClientPkg[rt]
	MockNet.Spawn(b.Mock, function()
		ok, err = pcall(pkg.Runtime.Preload, rt, function()
			return rt.State == "Created"
		end)
		done = true
	end)
	for _ = 1, FRAMES do
		if done then
			return if ok then nil else tostring(err)
		end
		step(b.Mock)
	end
	error(`Preload did not finish within {FRAMES} frames`, 0)
end

-- Strip the position prefix to compare the error message from the stripped package.
local function seamMessage(pkg, rt): string
	local ok, err = pcall(pkg.CryptoLink.Ensure, rt)
	expect(ok).toBe(false)
	local text = (string.gsub(tostring(err), "^[^\n]-:%d+: ", ""))
	local whose = if rt.Realm == "Client" then "the server's " else ""
	expect(text).toBe(
		`Signet: {whose}Profile.Mode "Integrity" needs the Security folder ({pkg.Copy:GetFullName()}.Security), which`
			.. ' this copy does not have (a Mode Off build). Restore it, or set Profile = { Mode = "Off" } in'
			.. " ServerScriptService.SignetConfig. Signet never falls back to Off."
	)
	return text
end

describe("a stripped copy without the crypto folder", function()
	it("boots Mode Off through Preload and Start on both sides, handshakes and carries traffic", function()
		local s, c = stripped(), stripped()
		table.insert(copies, s.Copy)
		table.insert(copies, c.Copy)
		expect(s.Copy:FindFirstChild("Security")).toBeNil()
		expect(c.Copy:FindFirstChild("Security")).toBeNil()
		local b = boot(s)
		expect(b.ServerFrames > 0).toBe(true)
		expect(b.Published).toBe("Off")
		local player, rt = join(b, nil, c)
		expect(b.Server.Crypto).toBeNil()
		expect(rt.Crypto).toBeNil()
		expect(rt.Profile.Mode).toBe(c.Internal.Const.Mode.Off)
		flows(b, player, rt)
		local p2, other = join(b, nil, c)
		expect(other.Crypto).toBeNil()
		flows(b, p2, other)
		expect(s.CryptoLink.Loaded()).toBe(false)
		expect(c.CryptoLink.Loaded()).toBe(false)
	end)

	it("a client that read no mode at Preload sends a keyless Hello; its Off server admits it", function()
		local s, c = stripped(), stripped()
		table.insert(copies, s.Copy)
		table.insert(copies, c.Copy)
		local b = boot(s)
		local reads = 0
		local player, rt = join(b, function(client)
			local read = client.Host.ServerMode
			client.Host.ServerMode = function(value)
				reads += 1
				if reads == 1 then
					return nil -- mode attribute still in transit during Preload
				end
				return read(value)
			end
		end, c)
		expect(reads >= 2).toBe(true)
		expect(rt.Crypto).toBeNil()
		expect(rt.Profile.Mode).toBe(c.Internal.Const.Mode.Off)
		flows(b, player, rt)
		expect(c.CryptoLink.Loaded()).toBe(false)
	end)

	it("a server configured Integrity fails at Preload with the seam's error, and Start raises it again", function()
		local s = stripped()
		table.insert(copies, s.Copy)
		local b = server(s)
		expect(s.Runtime.Configure(b.Server, { Profile = { Mode = "Integrity" } })).toBeNil()
		local err = preloadError(b, b.Server)
		expect(err).never.toBeNil()
		expect((string.find(err :: string, seamMessage(s, b.Server), 1, true))).never.toBeNil()
		expect(b.Server._EngineState).toBe("Failed")
		expect(function()
			s.Runtime.Start(b.Server)
		end).toThrow()
		expect(b.Server.Crypto).toBeNil()
		expect(MockNet.Stats(b.Mock).FiresS2C).toBe(0)
	end)

	it("a client whose server published Integrity fails at Preload with the seam's error, before any Hello", function()
		local s, c = stripped(), stripped()
		table.insert(copies, s.Copy)
		table.insert(copies, c.Copy)
		local b = boot(s)
		local _, rt = newClient(b, function(client)
			client.Host.ServerMode = function(_value)
				return "Integrity"
			end
		end, c)
		local err = preloadError(b, rt)
		expect(err).never.toBeNil()
		expect((string.find(err :: string, seamMessage(c, rt), 1, true))).never.toBeNil()
		expect(rt._EngineState).toBe("Failed")
		for _ = 1, 30 do
			step(b.Mock)
		end
		expect(MockNet.Stats(b.Mock).FiresC2S).toBe(0)
		expect(c.Runtime.IsReady(rt, nil)).toBe(false)
		expect(rt.Crypto).toBeNil()
	end)

	it(
		"a client that read no mode, whose server signs, fails at the Welcome with the seam's error: never Off",
		function()
			allowCrypto = true
			local c = stripped()
			table.insert(copies, c.Copy)
			local b = server()
			start(b.Mock, b.Server, nil)
			local player, rt = newClient(b, function(client)
				client.Host.ServerMode = function(_value)
					return nil
				end
			end, c)
			MockNet.Spawn(b.Mock, function()
				c.Runtime.Preload(rt, function()
					return rt.State == "Created"
				end)
				c.Runtime.Start(rt)
			end)
			local caught = {}
			for _ = 1, 120 do
				MockNet.Step(b.Mock)
				for _, err in MockNet.TakeErrors(b.Mock) do
					table.insert(caught, tostring(err))
				end
			end
			expect(#caught > 0).toBe(true)
			local seam = seamMessage(c, rt)
			for _, err in caught do
				expect((string.find(err, seam, 1, true))).never.toBeNil()
			end
			expect(MockNet.Stats(b.Mock).FiresC2S > 0).toBe(true)
			expect(c.Runtime.IsReady(rt, nil)).toBe(false)
			expect(b.Pkg.Runtime.IsReady(b.Server, player)).toBe(false)
			expect(rt.Crypto).toBeNil()
			expect(rt.Client.State).never.toBe("Ready")
		end
	)
end)
