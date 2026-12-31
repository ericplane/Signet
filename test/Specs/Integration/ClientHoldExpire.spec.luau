--!nonstrict
-- After 30 seconds without a grant the client drops and counts the waiting events.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local Session = require(ReplicatedStorage.Packages.Signet.Session.Server)

local it, expect, afterEach = JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net, t = Harness.Net, Harness.Net.T
local track = Harness.Tracker()
afterEach(track.Cleanup)

local Main = Net.Define("ClientHoldExpire", { Ping = Net.ToServer(t.U8) })
local Admin = Net.Define("ClientHoldExpireAdmin", {
	Kick = Net.ToServer(t.U8, { RateLimit = { PerSecond = 600, Burst = 1200 } }),
	Ban = Net.ToServer(t.U8, { Delivery = "Unordered" }),
	Look = Net.Call(t.U8, t.U8),
}, { Audience = "Granted" })

local function start(studio: boolean, mode: string?)
	local sim = track.Loopback(Main, { Players = 1, Defines = { Admin }, Mode = mode })
	local alice = sim.Players[1]
	local got = {}
	for _, name in { "Kick", "Ban" } do
		sim.ServerOf(Admin)[name].On(function(_, v)
			table.insert(got, v)
		end)
	end
	sim.ServerOf(Admin).Look.Handle(function(_, v)
		return v
	end)
	local client = Harness.Client(sim, alice)
	client.Studio = studio
	sim.Step()
	return sim, alice, sim.AsOf(Admin, alice), got, client
end

local function dropped(sim, alice, member)
	local d = sim.ClientNet(alice).Stats().Definitions["ClientHoldExpireAdmin." .. member]
	return { d.Sent, d.Dropped.HoldExpired }
end

for _, studio in { true, false } do
	it(`drops each event 30 s after it was fired ({if studio then "Studio" else "live"})`, function()
		local sim, alice, admin, got, client = start(studio)
		admin.Kick.Fire(1)
		sim.Run(10)
		admin.Ban.Fire(2)
		sim.Run(15)
		admin.Kick.Fire(3)
		sim.Run(4) -- 29 seconds since the first event
		expect(dropped(sim, alice, "Kick")).toEqual({ 2, 0 })
		sim.Run(3) -- 32 seconds since the first event
		expect(dropped(sim, alice, "Kick")).toEqual({ 2, 1 })
		expect(dropped(sim, alice, "Ban")).toEqual({ 1, 0 })
		-- At 42 seconds only Kick 3 is young enough to send. It has waited 17 seconds.
		sim.Run(10)
		expect(dropped(sim, alice, "Ban")).toEqual({ 1, 1 })
		sim.ServerNet.Server.Grant(alice, "ClientHoldExpireAdmin")
		sim.Step()
		expect(got).toEqual({ 3 })
		expect(Harness.Security(client).HoldExpired).toBe(2)
		admin.Kick.Fire(4)
		sim.Step()
		expect(got).toEqual({ 3, 4 })
	end)
end

it("delivers everything, in order, when the grant comes in time", function()
	local sim, alice, admin, got = start(false)
	for i = 1, 5 do
		admin.Kick.Fire(i)
		sim.Run(5)
	end
	sim.Run(4) -- first event now 29 seconds old
	sim.ServerNet.Server.Grant(alice, "ClientHoldExpireAdmin")
	sim.Step()
	expect(got).toEqual({ 1, 2, 3, 4, 5 })
	expect(dropped(sim, alice, "Kick")).toEqual({ 5, 0 })
end)

it("events fired before the handshake wait 30 s from its end", function()
	local sim = track.Loopback(Main, { Players = 1, Defines = { Admin }, Manual = true })
	local alice = sim.Players[1]
	local got = {}
	sim.ServerOf(Admin).Kick.On(function(_, v)
		table.insert(got, v)
	end)
	sim.AsOf(Admin, alice).Kick.Fire(7)
	Harness.StepUntil(sim, function()
		return Harness.Ready(sim, alice)
	end, 600, "handshake")
	sim.Run(28)
	expect(dropped(sim, alice, "Kick")).toEqual({ 1, 0 })
	sim.Run(4)
	expect(dropped(sim, alice, "Kick")).toEqual({ 1, 1 })
	expect(got).toEqual({})
end)

it("the room comes back: a full queue takes new events once the old ones expired", function()
	local sim, alice, admin, got = start(false)
	for i = 1, 130 do -- room for 128 events
		admin.Kick.Fire(i)
	end
	local stats = sim.ClientNet(alice).Stats().Definitions["ClientHoldExpireAdmin.Kick"].Dropped
	expect(stats.Startup).toBe(2)
	sim.Run(32)
	expect(dropped(sim, alice, "Kick")[2]).toBe(128)
	admin.Kick.Fire(200)
	sim.ServerNet.Server.Grant(alice, "ClientHoldExpireAdmin")
	sim.Step()
	expect(got).toEqual({ 200 })
end)

it("a held call ends by its own deadline and is not counted again", function()
	local sim, alice, admin = start(false)
	local result = sim.Await(function()
		return admin.Look.Try(1)
	end, 600)
	expect(result.Ok).toBe(false)
	sim.Run(35)
	expect(dropped(sim, alice, "Look")[2]).toBe(0)
	expect(Harness.Security(Harness.Client(sim, alice)).HoldExpired).toBe(0)
	sim.ServerNet.Server.Grant(alice, "ClientHoldExpireAdmin")
	sim.Step()
	local again = sim.Await(function()
		return admin.Look.Try(5)
	end, 600)
	expect(again).toEqual({ Ok = true, Value = 5 })
end)

for _, mode in Harness.Modes do
	it(`new keys give an old click no more time ({mode})`, function()
		local sim, alice, admin, got, client = start(false, mode)
		admin.Kick.Fire(1)
		sim.Run(20)
		Session.Rehello(Harness.Server(sim), Harness.Session(sim, alice), 2)
		sim.Run(3)
		admin.Kick.Fire(2)
		sim.Run(10) -- 33 seconds after the first event and 10 after the second
		sim.ServerNet.Server.Grant(alice, "ClientHoldExpireAdmin")
		sim.Step()
		expect(got).toEqual({ 2 })
		expect(dropped(sim, alice, "Kick")).toEqual({ 2, 1 })
		expect(Harness.Security(client).HoldExpired).toBe(1)
	end)

	it(`what is fired while new keys are made comes after what was held before ({mode})`, function()
		-- At 29.8 seconds the first event expires during the handshake.
		for _, age in { 5, 29.8 } do
			local sim, alice, admin, got, client = start(false, mode)
			admin.Kick.Fire(1)
			sim.Run(age)
			Harness.MockNet.SetConditions(sim._MockNet, { Latency = 0.15 })
			Session.Rehello(Harness.Server(sim), Harness.Session(sim, alice), 2)
			Harness.StepUntil(sim, function()
				return client.Client.State ~= "Ready" and client.Client.State ~= "Keyed"
			end, 120, "the client starts over")
			admin.Kick.Fire(2)
			-- The new Welcome includes this grant.
			sim.ServerNet.Server.Grant(alice, "ClientHoldExpireAdmin")
			sim.Run(3)
			admin.Kick.Fire(3)
			sim.Run(1)
			expect(got).toEqual(if age > 29 then { 2, 3 } else { 1, 2, 3 })
			expect(dropped(sim, alice, "Kick")).toEqual({ 3, if age > 29 then 1 else 0 })
			expect(#sim.Violations(alice)).toBe(0)
		end
	end)

	it(`a grant or a full queue right after the 30 s finds the old clicks gone ({mode})`, function()
		for _, granted in { true, false } do
			local sim, alice, admin, got = start(false, mode)
			admin.Kick.Fire(1)
			sim.Run(0.5)
			for _ = 1, 128 do
				admin.Kick.Fire(2) -- no room for the last event
			end
			sim.Run(30.06)
			if not granted then
				admin.Kick.Fire(3)
				admin.Kick.Fire(4)
				sim.Run(1)
			end
			sim.ServerNet.Server.Grant(alice, "ClientHoldExpireAdmin")
			sim.Run(1)
			expect(got).toEqual(if granted then {} else { 3, 4 })
			expect(dropped(sim, alice, "Kick")).toEqual({ if granted then 128 else 130, 128 })
			local stats = sim.ClientNet(alice).Stats().Definitions["ClientHoldExpireAdmin.Kick"].Dropped
			expect(stats.Startup).toBe(1)
		end
	end)
end
