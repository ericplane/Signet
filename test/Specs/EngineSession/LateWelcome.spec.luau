--!nonstrict
-- A second or late Welcome is ignored once the client has its keys. Even a truncated
-- Welcome must be ignored before parsing.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local describe, it, expect, jest, beforeEach =
	JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.jest, JestGlobals.beforeEach

local Fakes = require(script.Parent.Fakes)
Fakes.Mock(jest)

local Signet = ReplicatedStorage.Packages.Signet
local Client = require(Signet.Session.Client)
local Server = require(Signet.Session.Server)
local Const = require(Signet.Core.Const)

local rt, server, serverPlayer, cs

local function hellos(): { buffer }
	local out = {}
	for _, f in Fakes.Fires(rt, "H") do
		table.insert(out, f.Frame)
	end
	return out
end

local function serverWelcome(): buffer
	local list = hellos()
	Server.OnHello(server, serverPlayer, list[#list])
	Server.RunJobs(server, 1)
	local fires = Fakes.Fires(server, "H", serverPlayer)
	return fires[#fires].Frame
end

beforeEach(function()
	Fakes.Reset()
	server = Fakes.Runtime("Server")
	serverPlayer = Fakes.Player(server, 88)
	rt = Fakes.Runtime("Client", { CpuStep = 0.00001 })
	rt.Host.LocalPlayer = { UserId = serverPlayer.UserId }
	cs = rt.Client
end)

describe("a second or late Welcome", function()
	it("ignores a Welcome arriving after the client is already Keyed without failing or re-handshaking", function()
		Client.Start(rt)
		local welcome = serverWelcome()
		Client.OnH(rt, welcome)
		expect(cs.State).toBe("Keyed")

		local readsBefore = Fakes.Count("Handshake.ReadWelcome")
		local hellosBefore = #hellos()
		local keysBefore = cs.Keys

		Client.OnH(rt, welcome)
		local badWelcome = buffer.create(1)
		buffer.writeu8(badWelcome, 0, Const.Msg.Welcome)
		Client.OnH(rt, badWelcome)

		expect(cs.State).toBe("Keyed")
		expect(cs.Keys).toBe(keysBefore)
		expect(cs.WelcomeFailures).toBe(0)
		expect(Fakes.Count("Handshake.ReadWelcome")).toBe(readsBefore)
		expect(#hellos()).toBe(hellosBefore)
	end)
end)
