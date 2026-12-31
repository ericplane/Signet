--!nonstrict
-- A record still in flight at revocation must neither count towards the next grant nor
-- earn the player a strike while the server waits for confirmation.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local Session = require(ReplicatedStorage.Packages.Signet.Session.Server)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net, t = Harness.Net, Harness.Net.T
local track = Harness.Tracker()
afterEach(track.Cleanup)

local Main = Net.Define("RegrantInFlight", { Ping = Net.ToServer(t.U8) })
local Shop = Net.Define("RegrantInFlightShop", {
	Blob = Net.ToServer(t.Buffer(10000)),
	Race = Net.ToServer(t.U8, { Delivery = "Unordered" }),
	Tight = Net.ToServer(t.U8, { Delivery = "Unordered", RateLimit = { PerSecond = 10, Burst = 40 } }),
	Shot = Net.ToServer(t.U8, { Delivery = "Unreliable" }),
}, { Audience = "Granted" })

local function start(mode: string, limits: { [string]: number }?)
	local sim = track.Loopback(Main, {
		Mode = mode,
		Players = 1,
		Defines = { Shop },
		Config = { Server = { Limits = limits or {} } },
	})
	local alice = sim.Players[1]
	local got = {}
	for _, name in { "Blob", "Race", "Shot" } do
		sim.ServerOf(Shop)[name].On(function(_, v)
			table.insert(got, if type(v) == "buffer" then buffer.len(v) else v)
		end)
	end
	sim.ServerNet.Server.Grant(alice, "RegrantInFlightShop")
	sim.Run(1)
	return sim, alice, got, sim.AsOf(Shop, alice)
end

local function again(sim, alice)
	sim.ServerNet.Server.Revoke(alice, "RegrantInFlightShop")
	sim.ServerNet.Server.Grant(alice, "RegrantInFlightShop")
end

for _, mode in Harness.Modes do
	describe(`a define revoked and granted again ({mode})`, function()
		it("does not take the event whose fragments were on their way", function()
			local sim, alice, got, shop = start(mode, { MaxRelFrame = 128 })
			shop.Blob.Fire(buffer.create(6000))
			Harness.StepUntil(sim, function()
				return Harness.Session(sim, alice).Reasm ~= nil
			end, 120, "the first fragment")
			again(sim, alice)
			sim.Run(3)
			shop.Blob.Fire(buffer.create(5))
			sim.Run(1)
			expect(got).toEqual({ 5 })
			expect(sim.Violations(alice)).toEqual({})
		end)

		it("does not take an Unordered event's late datagram, whose reliable copy came before", function()
			local sim, alice, got, shop = start(mode)
			Harness.MockNet.SetConditions(sim._MockNet, { Latency = 0.1, Reorder = 1, ReorderDelay = 5 })
			shop.Race.Fire(21)
			Harness.Frames(sim, 1)
			expect(#sim._MockNet.Conns[alice].C2SU).toBe(1)
			again(sim, alice)
			sim.Run(3)
			shop.Race.Fire(22)
			sim.Run(6)
			expect(got).toEqual({ 22 })
			expect(sim.Violations(alice)).toEqual({})
		end)

		it("takes a new Unordered event, once, whose datagram overtakes the confirmation", function()
			local sim, alice, got, shop = start(mode)
			local ds = Harness.Client(sim, alice).DefinesByName.RegrantInFlightShop
			local slot = ds.Slot
			Harness.MockNet.SetConditions(sim._MockNet, { Latency = 0.05 })
			again(sim, alice)
			-- Let the new grant leave before losing the client's first reply.
			Harness.Frames(sim, 1)
			Harness.MockNet.SetConditions(sim._MockNet, { Loss = 1, Resend = 0.5 })
			Harness.StepUntil(sim, function()
				return ds.Acked and ds.Slot ~= slot
			end, 30, "the client has the define again")
			Harness.MockNet.SetConditions(sim._MockNet, { Loss = 0 })
			shop.Race.Fire(7)
			sim.Run(0.2)
			expect(#sim._MockNet.Conns[alice].C2SU).toBe(0)
			-- The datagram arrives without identifying which grant it belongs to.
			expect(got).toEqual({})
			sim.Run(1)
			shop.Race.Fire(8)
			sim.Run(1)
			expect(got).toEqual({ 7, 8 })
			expect(sim.Violations(alice)).toEqual({})
		end)
	end)

	it(
		`datagrams that overtake the confirmation of a grant are not charged for the reliable copies ({mode})`,
		function()
			local sim = track.Loopback(Main, { Mode = mode, Players = 1, Defines = { Shop } })
			local alice = sim.Players[1]
			local got = {}
			sim.ServerOf(Shop).Tight.On(function(_, v)
				table.insert(got, v)
			end)
			sim.Run(1)
			Harness.MockNet.SetConditions(sim._MockNet, { Latency = 0.05 })
			sim.ServerNet.Server.Grant(alice, "RegrantInFlightShop")
			-- Let the grant leave before losing the client's first reply.
			Harness.Frames(sim, 1)
			Harness.MockNet.SetConditions(sim._MockNet, { Loss = 1, Resend = 0.5 })
			Harness.StepUntil(sim, function()
				return Harness.Client(sim, alice).DefinesByName.RegrantInFlightShop.Acked
			end, 30, "the client has the define")
			Harness.MockNet.SetConditions(sim._MockNet, { Loss = 0 })
			local sent = {}
			for i = 1, 40 do
				sim.AsOf(Shop, alice).Tight.Fire(i)
				sent[i] = i
			end
			sim.Run(0.2)
			-- Datagrams that beat the confirmation must wait for the reliable copies.
			expect(got).toEqual({})
			sim.Run(1)
			expect(got).toEqual(sent)
			expect(sim.Violations(alice)).toEqual({})
		end
	)

	it(`a datagram that arrives after a revoke and new keys earns nothing ({mode})`, function()
		-- In Integrity mode a datagram that outlives the previous keys is
		-- indistinguishable from a forgery.
		for _, delay in if mode == "Off" then { 0.6, 3.5 } else { 0.6 } do
			for _, revoked in { true, false } do
				local sim, alice, got, shop = start(mode)
				local generation = Harness.Session(sim, alice).Generation
				Harness.MockNet.SetConditions(sim._MockNet, { Latency = 0.02, Reorder = 1, ReorderDelay = delay })
				shop.Shot.Fire(4)
				Harness.Frames(sim, 1)
				expect(#sim._MockNet.Conns[alice].C2SU).toBe(1)
				if revoked then
					sim.ServerNet.Server.Revoke(alice, "RegrantInFlightShop")
				end
				Session.Rehello(Harness.Server(sim), Harness.Session(sim, alice), 2)
				sim.Run(delay + 0.5)
				expect(Harness.Session(sim, alice).Generation > generation).toBe(true)
				if revoked then
					expect(got).toEqual({})
				end
				expect(sim.Violations(alice)).toEqual({})
				expect(sim.ServerNet.Server.Score(alice)).toBe(0)
			end
		end
	end)
end
