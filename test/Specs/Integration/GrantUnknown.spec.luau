--!nonstrict
-- Studio reports a Grant for a define name that never registers.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Net = require(ReplicatedStorage.Packages.Signet)
local SignetTest = require(ReplicatedStorage.DevPackages.SignetTest)
local Harness = require(script.Parent.Harness)

local it, expect = JestGlobals.it, JestGlobals.expect
local t = Net.T

local Public = Net.Define("GrantUnknown", { Ping = Net.ToServer(t.None) })
local Admin = Net.Define("GrantUnknownAdmin", { Stats = Net.Call(t.None, t.U16) }, { Audience = "Granted" })

it("a misspelled Grant logs DEFINE_NOT_REGISTERED with a did-you-mean; a right one logs nothing", function()
	local sim = SignetTest.Loopback(Public, { Players = 1, Defines = { Admin } })
	local alice = sim.Players[1]
	local records = {}
	local connection = Net.OnLog(function(record)
		table.insert(records, record)
	end)
	sim.ServerOf(Admin).Stats.Handle(function()
		return 7
	end)
	sim.ServerNet.Server.Grant(alice, "GrantUnknownAdmn")
	sim.ServerNet.Server.Grant(alice, "GrantUnknownAdmn")
	sim.Run(12)
	local refused = sim.Await(function()
		return sim.AsOf(Admin, alice).Stats.Try()
	end, 600)
	expect(refused.Ok).toBe(false)
	connection:Disconnect()
	local found = {}
	for _, record in records do
		if record.Code == "DEFINE_NOT_REGISTERED" then
			table.insert(found, record.Message)
		end
	end
	expect(#found).toBe(1)
	expect(found[1]).toContain("Net.Server.Grant: no define named 'GrantUnknownAdmn'")
	expect(found[1]).toContain("did you mean 'GrantUnknownAdmin'?")
	table.clear(records)
	connection = Net.OnLog(function(record)
		table.insert(records, record)
	end)
	sim.ServerNet.Server.Grant(alice, "GrantUnknownAdmin")
	sim.Run(12)
	connection:Disconnect()
	for _, record in records do
		expect(record.Code).never.toBe("DEFINE_NOT_REGISTERED")
	end
	local granted = sim.Await(function()
		return sim.AsOf(Admin, alice).Stats.Try()
	end, 600)
	expect(granted).toEqual({ Ok = true, Value = 7 })
	sim.Destroy()
end)

it("a live server logs nothing about it", function()
	local sim = SignetTest.Loopback(Public, { Players = 1, Defines = { Admin } })
	local rt = Harness.Server(sim)
	rt.Studio, rt.Host.IsStudio = false, false
	local codes = {}
	local connection = Net.OnLog(function(record)
		table.insert(codes, record.Code)
	end)
	sim.ServerNet.Server.Grant(sim.Players[1], "GrantUnknownLive")
	sim.Run(12)
	connection:Disconnect()
	expect(codes).toEqual({})
	sim.Destroy()
end)
