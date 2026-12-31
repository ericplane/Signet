--!nonstrict
-- A client that fires on a define it was not granted is told about the grant.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Net = require(ReplicatedStorage.Packages.Signet)
local SignetTest = require(ReplicatedStorage.DevPackages.SignetTest)
local Harness = require(script.Parent.Harness)

local it, expect = JestGlobals.it, JestGlobals.expect
local t = Net.T

local Bundle = Net.Define("UngrantedText", { Ping = Net.ToServer(t.U8) })
local function admin(name: string)
	return Net.Define(name, { Kick = Net.ToServer(t.U8) }, { Audience = "Granted" })
end
-- Each define gets one warning, so the two cases need separate defines.
local Late, Early = admin("UngrantedTextAdmin"), admin("UngrantedTextEarly")
local Live = admin("UngrantedTextLive")

for _, early in { false, true } do
	local when = if early then "before its handshake" else "after its handshake"
	local Admin = if early then Early else Late
	it(`the Studio line for a define that was not granted names the grant, fired {when}`, function()
		local sim = SignetTest.Loopback(Bundle, { Players = 1, Defines = { Admin }, Manual = early })
		local alice = sim.Players[1]
		local got = 0
		sim.ServerOf(Admin).Kick.On(function()
			got += 1
		end)
		local lines = {}
		local connection = Net.OnLog(function(record)
			if record.Code == "DEFINE_NOT_REGISTERED" then
				table.insert(lines, record.Message)
			end
		end)
		if not early then
			sim.Step()
		end
		sim.AsOf(Admin, alice).Kick.Fire(1)
		sim.Run(12)
		connection:Disconnect()
		expect(got).toBe(0)
		expect(#lines).toBe(1)
		expect(lines[1]).toContain("Net.Server.Grant")
		sim.Destroy()
	end)
end

it("a live client logs no such line and keeps no note of the wait", function()
	local sim = SignetTest.Loopback(Bundle, { Players = 1, Defines = { Live } })
	local alice = sim.Players[1]
	local rt = Harness.Client(sim, alice)
	rt.Studio = false
	local lines = 0
	local connection = Net.OnLog(function(record)
		if record.Code == "DEFINE_NOT_REGISTERED" then
			lines += 1
		end
	end)
	sim.AsOf(Live, alice).Kick.Fire(1)
	expect(next(rt.Sched.Hold.ClientHeldAt) == nil).toBe(true)
	sim.Run(12)
	connection:Disconnect()
	expect(lines).toBe(0)
	sim.Destroy()
end)
