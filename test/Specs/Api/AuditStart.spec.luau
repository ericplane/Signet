--!nonstrict
-- Only a Studio server emits the attack-surface summary on startup.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local jest = JestGlobals.jest
local Signet = ReplicatedStorage.Packages.Signet
local Runtime = {}
local Rpc = {}
local Platform = {}
local auditRequires = 0
jest.mock(Signet.Runtime, function()
	return Runtime
end)
jest.mock(Signet.Rpc.Rpc, function()
	return Rpc
end)
jest.mock(Signet.Platform.Roblox, function()
	return Platform
end)
jest.mock(Signet.Debug.Audit, function()
	auditRequires += 1
	return jest.requireActual(Signet.Debug.Audit)
end)
-- Api.Internal captures this function when it loads.
function Rpc.Failure(callError, call, detail)
	return { Error = callError, Call = call, Detail = detail }
end
local Api = require(Signet.Api)
local Define = require(Signet.Schema.Define)
local Env = require(Signet.Core.Env)
local Log = require(Signet.Features.Log)
local TestHost = require(script.Parent.Parent.Parent.Helpers.TestHost)
local Fakes = require(script.Parent.Fakes)

local describe, it, expect, beforeEach, afterEach =
	JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.beforeEach, JestGlobals.afterEach

local delays, lines
beforeEach(function()
	delays, lines = {}, {}
	table.clear(Runtime)
	table.clear(Platform)
	Define.Reset()
	Log.Reset()
	TestHost.SetEcho(false)
	Platform.Seams = function(realm)
		local seams = Fakes.Runtime({ Realm = realm })
		return {
			Transport = {},
			Clock = seams.Clock,
			Scheduler = seams.Scheduler,
			Entropy = {},
			Host = seams.Host,
		}
	end
	-- Runtime.New takes the realm from Env and the Studio flag from Host.IsStudio.
	Runtime.New = function(options)
		local rt = Fakes.Runtime({ Realm = options.Realm, Default = options.Default, Studio = Env.IsStudio() })
		rt.Scheduler.Delay = function(seconds, callback, ...)
			table.insert(delays, { Seconds = seconds, Callback = callback, Args = table.pack(...) })
		end
		return rt
	end
	Runtime.Register = function() end
	Runtime.Preload = function() end
	Runtime.Start = function(rt)
		rt.State = "Started"
	end
	Runtime.Stop = function(rt)
		rt.State = "Stopped"
	end
	Log.OnLog(function(record)
		if record.Code == "ATTACK_SURFACE" then
			table.insert(lines, record)
		end
	end)
end)

afterEach(function()
	Api.Stop()
	Fakes.RestoreAll()
	Define.Reset()
	Log.Reset()
	Env.Override(nil)
	TestHost.SetEcho(true)
end)

-- Starts the default runtime for this host and lets its first
-- player finish the handshake.
local function startAndJoin(): any
	local rt = Api.Default()
	Api.Start()
	expect(rt.State).toBe("Started")
	rt.Signals.Ready:Fire(Fakes.Player(1))
	return rt
end

local function runDelays()
	for _, delay in table.clone(delays) do
		delay.Callback(table.unpack(delay.Args, 1, delay.Args.n))
	end
end

describe("Api.Start (first: nothing may have loaded Debug/Audit yet)", function()
	it("never requires Debug/Audit or arms the line on a live server or a client, in Studio too", function()
		for _, host in { { Studio = false, Realm = "Server" }, { Studio = true, Realm = "Client" } } do
			Env.Override(host)
			local rt = startAndJoin()
			expect(rt.Studio).toBe(host.Studio)
			expect(delays).toEqual({})
			runDelays()
			expect(lines).toEqual({})
			Api.Stop()
		end
		expect(auditRequires).toBe(0)
	end)

	it("arms one line on a Studio server: a second after the first player's handshake, once", function()
		Env.Override({ Studio = true, Realm = "Server" })
		local rt = Api.Default()
		Api.Start()
		expect(auditRequires).toBe(1)
		expect(delays).toEqual({})
		rt.Signals.Ready:Fire(Fakes.Player(1))
		rt.Signals.Ready:Fire(Fakes.Player(2))
		local Audit = require(Signet.Debug.Audit)
		expect(#delays).toBe(1)
		expect(delays[1].Seconds).toBe(Audit.ArmDelay)
		runDelays()
		expect(#lines).toBe(1)
		expect(lines[1].Level).toBe("Info")
		expect(lines[1].Message).toBe("Signet: " .. Audit.Summary({}))
	end)

	it("prints nothing when the runtime stopped within that second", function()
		Env.Override({ Studio = true, Realm = "Server" })
		local rt = startAndJoin()
		expect(#delays).toBe(1)
		Api.Stop()
		expect(rt.State).toBe("Stopped")
		runDelays()
		expect(lines).toEqual({})
	end)
end)
