--!nonstrict
-- Revoking a grant must withdraw queued records even during a send. A new grant must
-- keep its own traffic.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local it, expect, afterEach = JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net, t = Harness.Net, Harness.Net.T
local track = Harness.Tracker()
afterEach(track.Cleanup)

local Base = Net.Define("AuditPublic", { Ping = Net.ToServer(t.U8), Quiet = Net.ToServer(t.U8) })
local Admin = Net.Define("AuditAdmin", {
	Ask = Net.CallClient(t.U8, t.U8),
	Data = Net.ToClient(t.U8),
	Bulk = Net.ToClient(t.U8, { Priority = "Bulk", Broadcast = "Never" }),
	Flash = Net.ToClient(t.U8, { Delivery = "Unreliable" }),
}, { Audience = "Granted" })

for _, mode in Harness.Modes do
	it("withdraws unsent records on revocation in " .. mode, function()
		local sim = track.Loopback(Admin, { Mode = mode, Defines = { Base, Admin } })
		local p = sim.Players[1]
		local face = sim.As(p)
		local received, result = {}, nil
		local function log(value)
			table.insert(received, value)
			return value
		end
		face.Ask.Handle(log)
		face.Data.On(log)
		face.Bulk.On(log)
		face.Flash.On(log)
		sim.ServerNet.Server.Grant(p, "AuditAdmin")
		sim.Step(6)
		sim.Server.Data.Fire(p, 1)
		sim.Server.Bulk.FireAll(2)
		sim.Server.Flash.Fire(p, 3)
		sim.Spawn(function()
			result = sim.Server.Ask.Try(p, 4)
		end)
		sim.ServerNet.Server.Revoke(p, "AuditAdmin")
		sim.Step(6)
		expect(result.Error).toBe("Rejected")
		expect(received).toEqual({})
		expect(next(Harness.Server(sim).Sessions[p]._Held) == nil).toBe(true)
		sim.ServerNet.Server.Grant(p, "AuditAdmin")
		sim.Server.Data.Fire(p, 5)
		sim.Step(6)
		expect(received).toEqual({ 5 })
	end)

	it("rechecks the grant after an outbound hook in " .. mode, function()
		local sim = track.Loopback(Admin, { Mode = mode, Defines = { Base, Admin } })
		local p = sim.Players[1]
		local seen = 0
		sim.As(p).Data.On(function()
			seen += 1
		end)
		sim.ServerNet.Server.Grant(p, "AuditAdmin")
		sim.Step(6)
		sim.ServerNet.Use({
			Name = "Withdraw",
			Outbound = function(ctx)
				if ctx.Event == "AuditAdmin.Data" then
					sim.ServerNet.Server.Revoke(p, "AuditAdmin")
				end
			end,
		})
		sim.Server.Data.Fire(p, 1)
		sim.Step(6)
		expect(seen).toBe(0)
	end)

	it("withdraws pre-manifest records and keeps traffic after the next grant in " .. mode, function()
		local sim = track.Loopback(Admin, { Mode = mode, Defines = { Base, Admin }, Players = 0, Manual = true })
		local p = sim.AddPlayer({ LoadDelay = 0.1 })
		local seen = {}
		local function log(v)
			table.insert(seen, v)
		end
		sim.As(p).Data.On(log)
		sim.As(p).Bulk.On(log)
		sim.ServerNet.Server.Grant(p, "AuditAdmin")
		sim.Server.Data.Fire(p, 1)
		sim.Server.Bulk.FireAll(2)
		sim.ServerNet.Server.Revoke(p, "AuditAdmin")
		sim.ServerNet.Server.Grant(p, "AuditAdmin")
		sim.Server.Data.Fire(p, 3)
		sim.Server.Bulk.FireAll(4)
		sim.Run(2)
		table.sort(seen)
		expect(seen).toEqual({ 3, 4 })
	end)
end

local during: (() -> ())? = nil
local Converting = Net.Define("AuditConverting", {
	Signal = Net.ToClient(t.Wrap(t.U8, function(v)
		local fn = during
		during = nil
		if fn ~= nil then
			fn()
		end
		return v
	end, function(v)
		return v
	end)),
})

for _, ready in { false, true } do
	it(`a revoke and a new grant inside a converter withdraw the older sends only, ready = {ready}`, function()
		local sim = track.Loopback(Converting, { Defines = { Converting, Admin }, Players = 0, Manual = true })
		local p = sim.AddPlayer({ LoadDelay = 0.1 })
		local server, admin = sim.ServerNet.Server, sim.ServerOf(Admin)
		local seen, asked, signals, result = {}, 0, {}, nil
		sim.AsOf(Admin, p).Data.On(function(v)
			table.insert(seen, v)
		end)
		sim.AsOf(Admin, p).Ask.Handle(function(v)
			asked += 1
			return v
		end)
		sim.As(p).Signal.On(function(v)
			table.insert(signals, v)
		end)
		server.Grant(p, "AuditAdmin")
		if ready then
			sim.Run(2)
		end
		admin.Data.Fire(p, 1)
		sim.Spawn(function()
			result = admin.Ask.Try(p, 9)
			server.Grant(p, "AuditAdmin")
			admin.Data.Fire(p, 2)
		end)
		during = function()
			server.Revoke(p, "AuditAdmin")
		end
		sim.Server.Signal.Fire(p, 3)
		sim.Run(2)
		expect(result.Error).toBe("Rejected")
		expect(seen).toEqual({ 2 })
		expect(signals).toEqual({ 3 })
		expect(asked).toBe(0)
	end)
end

-- The 33,000-byte record exceeds the 16 KB burst. It waits for the client to
-- acknowledge the define and then leaves in parts.
local ServerSession = require(ReplicatedStorage.Packages.Signet.Session.Server)
local Transfers = Net.Define("AuditTransfers", { Sync = Net.ToClient(t.Buffer(40000)) })
local Granted = Net.Define("AuditGranted", { Data = Net.ToClient(t.Buffer(40000)) }, { Audience = "Granted" })

local CASES = { alone = { 33000 }, ["granted again"] = { 33000, 9 }, flagged = {}, ["re-keyed"] = {} }
for case, want in CASES do
	it(`a revoke in the middle of a held transfer leaves the lane free ({case})`, function()
		local sim = track.Loopback(Transfers, {
			Defines = { Transfers, Granted },
			Config = { Server = { OutboundBurst = 16384, OutboundBytesPerSecond = 100000 } },
		})
		local p = sim.Players[1]
		local server, face = sim.ServerNet.Server, sim.ServerOf(Granted)
		local received, granted = {}, {}
		sim.As(p).Sync.On(function(v)
			table.insert(received, buffer.len(v))
		end)
		sim.AsOf(Granted, p).Data.On(function(v)
			table.insert(granted, buffer.len(v))
		end)
		server.Grant(p, "AuditGranted")
		face.Data.Fire(p, buffer.create(33000))
		face.Data.Fire(p, buffer.create(7))
		local ps = Harness.PlayerState(sim, p)
		Harness.StepUntil(sim, function()
			for _, q in ps.Holds do
				if q.Records.Head == 1 and q.Records.HeadOff > 0 then
					return true
				end
			end
			return false
		end, 120, "the first part of the held transfer")
		server.Revoke(p, "AuditGranted")
		if case == "granted again" then
			server.Grant(p, "AuditGranted")
			face.Data.Fire(p, buffer.create(9))
		elseif case == "flagged" then
			server.Flag(p, "test", "Critical")
			server.Unquarantine(p)
		elseif case == "re-keyed" then
			ServerSession.Rehello(Harness.Server(sim), Harness.Session(sim, p), 2)
		end
		sim.Server.Sync.Fire(p, buffer.create(35000))
		sim.Run(4)
		expect(received).toEqual({ 35000 })
		expect(granted).toEqual(want)
		expect(ps.HoldBytes).toBe(0)
		expect(next(ps.Holds)).toBeNil()
		local dropped = sim.Stats().Definitions["AuditGranted.Data"].Dropped
		expect(dropped.NotGranted).toBe(1)
		if case == "re-keyed" then
			-- A key change invalidates the first part and the server never resends it.
			expect(dropped.Late).toBe(1)
		end
	end)
end

local Power = Net.Define("AuditPower", {
	Use = Net.ToServer(t.U8),
	Other = Net.ToServer(t.U8),
	Unheard = Net.ToServer(t.U8),
	Polled = Net.ToServer(t.U8),
	Ask = Net.Call(t.U8, t.U8),
	Late = Net.Call(t.U8, t.U8),
}, { Audience = "Granted" })

for _, mode in Harness.Modes do
	it("hands the game nothing more of what has arrived once the define is revoked in " .. mode, function()
		local sim = track.Loopback(Base, { Mode = mode, Defines = { Base, Power }, Players = 2 })
		local alice, bob = sim.Players[1], sim.Players[2]
		local server, power = sim.ServerNet.Server, sim.ServerOf(Power)
		local heard, settled = {}, {}
		local function log(name)
			return function(player, v)
				table.insert(heard, `{name} {if player == alice then "alice" else "bob"} {v}`)
				return v
			end
		end
		local poll = Net.Iter(power.Polled)
		local use = log("Use")
		power.Use.On(function(player, v)
			use(player, v)
			if v == 1 then
				server.Revoke(player, "AuditPower") -- single-use grant
			end
		end)
		power.Other.On(log("Other"))
		power.Ask.Handle(log("Ask"))
		sim.Server.Ping.On(log("Ping"))
		server.Grant(alice, "AuditPower")
		server.Grant(bob, "AuditPower")
		sim.Step(6)
		for _, player in { alice, bob } do
			local face = sim.AsOf(Power, player)
			for name in { Ask = true, Late = true } do
				sim.Spawn(function()
					settled[`{name} {player == alice}`] = face[name].Try(7).Error or "Ok"
				end)
			end
			face.Unheard.Fire(3)
			face.Polled.Fire(4)
			sim.As(player).Quiet.Fire(9)
		end
		sim.Step(4)
		heard = {}
		local before = Harness.PlayerState(sim, alice).Memory
		local face = sim.AsOf(Power, alice)
		face.Use.Fire(1)
		face.Use.Fire(2)
		face.Other.Fire(5)
		sim.Spawn(function()
			settled.Last = face.Ask.Try(8).Error
		end)
		sim.As(alice).Ping.Fire(6)
		sim.AsOf(Power, bob).Other.Fire(5)
		sim.Step(4)
		table.sort(heard)
		expect(heard).toEqual({ "Other bob 5", "Ping alice 6", "Use alice 1" })
		expect(Harness.PlayerState(sim, alice).Memory < before).toBe(true)
		heard = {}
		sim.Server.Quiet.On(log("Quiet"))
		power.Unheard.On(log("Unheard"))
		power.Late.Handle(log("Late"))
		for _, player, v in poll do
			log("Polled")(player, v)
		end
		sim.Step(4)
		table.sort(heard)
		expect(heard).toEqual({ "Late bob 7", "Polled bob 4", "Quiet alice 9", "Quiet bob 9", "Unheard bob 3" })
		expect(settled).toEqual({
			["Ask true"] = "Ok",
			["Ask false"] = "Ok",
			["Late true"] = "Rejected",
			["Late false"] = "Ok",
			Last = "Rejected",
		})
		local ps = Harness.PlayerState(sim, alice)
		expect({ ps.PreListenerCount, ps.IterCount, ps.RpcInFlight, ps.Memory }).toEqual({ 0, 0, 0, 0 })
		expect(#sim.Violations(alice)).toBe(0)
	end)
end

it("a reload with another schema is no revoke: what waits for a listener stays", function()
	local function define(node)
		return Net.Define("AuditReloaded", { Up = Net.ToServer(t.U8), Other = Net.ToServer(node) })
	end
	local sim = track.Loopback(define(t.U8), { Mode = "Off" })
	local up = sim.Server.Up
	sim.As(sim.Players[1]).Up.Fire(5)
	sim.Step(4)
	Harness.Internal.Runtime.Register(Harness.Server(sim), Harness.Internal.BundleRecord(define(t.U16)))
	local heard = {}
	up.On(function(_, v)
		table.insert(heard, v)
	end)
	expect(heard).toEqual({ 5 })
end)
