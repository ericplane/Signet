--!nonstrict
-- Large DEFINE_ACK and DEFINES records must split across frames without letting
-- dependent events overtake them.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local track = Harness.Tracker()
afterEach(track.Cleanup)

describe("large DEFINE_ACK and DEFINES control records", function()
	it("splits DEFINE_ACK across frames when many defines exceed a lowered MaxRelFrame", function()
		local bundles = {}
		for i = 1, 200 do
			bundles[i] = Net.Define("IntegrationCtrlAck_" .. i, {
				Up = Net.ToServer(t.U8),
			})
		end
		-- Acknowledging 200 defines takes about 480 bytes. Splitting at MaxRelFrame 128
		-- must avoid both Oversize and UnknownId.
		local sim = track.Loopback(bundles[1], {
			Players = 1,
			Defines = bundles,
			Mode = "Integrity",
			Config = { Server = { Limits = { MaxRelFrame = 128 } } },
		})
		local alice = sim.Players[1]
		local got = 0
		sim.ServerOf(bundles[200]).Up.On(function(_, v)
			got = v
		end)
		sim.AsOf(bundles[200], alice).Up.Fire(77)
		sim.Run(0.5)
		expect(got).toBe(77)
		expect(#sim.Violations(alice)).toBe(0)
	end)

	-- Ten acknowledgements take two frames. The second still has room for events.
	for mode, limit in { Off = 36, Integrity = 40 } do
		it(`sends all of a DEFINE_ACK before the first event, which needs it ({mode})`, function()
			local bundles = {}
			for i = 1, 10 do
				bundles[i] = Net.Define("IntegrationCtrlFirst_" .. i, { Up = Net.ToServer(t.U8) })
			end
			local sim = track.Loopback(bundles[1], {
				Players = 1,
				Defines = bundles,
				Mode = mode,
				Manual = true,
				Config = { Server = { Limits = { MaxRelFrame = limit } } },
			})
			local alice = sim.Players[1]
			local got = {}
			sim.ServerOf(bundles[10]).Up.On(function(_, v)
				table.insert(got, v)
			end)
			sim.AsOf(bundles[10], alice).Up.Fire(6) -- before the handshake
			sim.Run(3)
			expect(got).toEqual({ 6 })
			expect(#sim.Violations(alice)).toBe(0)
		end)
	end

	it("delivers a broadcast fired during a join once when CONFIRM and DEFINE_ACK take two frames", function()
		local Big = Net.Define("IntegrationCtrlBig", { Say = Net.ToClient(t.String(600)) })
		for seed = 1, 8 do
			local sim = track.Loopback(Big, {
				Players = 0,
				Mode = "Off",
				Manual = true,
				Seed = seed,
				-- These delays separate the arrival of CONFIRM and DEFINE_ACK.
				Conditions = { Latency = 0.08, Jitter = 0.04, Loss = 0.2, Resend = 0.1 },
				Config = { Server = { Limits = { EventsPerFrame = 1 } } },
			})
			-- The broadcast needs a recipient while the second player joins.
			sim.AddPlayer()
			sim.Run(1)
			local bob = sim.AddPlayer()
			local sent, got = {}, {}
			sim.As(bob).Say.On(function(text)
				table.insert(got, #text)
			end)
			for i = 1, 60 do
				sim.Server.Say.FireAll(string.rep("x", 400 + i))
				sent[i] = 400 + i
				sim.Step()
			end
			sim.Run(2)
			expect(got).toEqual(sent)
			expect(sim.ClientNet(bob).Debug.Why("IntegrationCtrlBig.Say")).toContain("no drops recorded")
		end
	end)

	it("splits large DEFINES batches so no S2C control frame exceeds MaxS2CFrame", function()
		local Base = Net.Define("IntegrationCtrlDefsBase", {
			Ping = Net.ToServer(t.U8),
		})
		local bundles = { Base }
		for i = 1, 1000 do
			table.insert(
				bundles,
				Net.Define("IntegrationCtrlDefs_" .. i, { Up = Net.ToServer(t.U8) }, { Audience = "Granted" })
			)
		end
		local sim = track.Loopback(Base, {
			Players = 1,
			Defines = bundles,
			Mode = "Integrity",
			Config = { Server = { OutboundBurst = 16384 } },
		})
		local alice = sim.Players[1]
		local srt = Harness.Server(sim)
		local session = Harness.Session(sim, alice)
		local toSend = {}
		for i = 2, #bundles do
			local rec = Harness.Internal.BundleRecord(bundles[i])
			local ds = srt.Defines[rec]
			srt.Registry.Grants[alice] = srt.Registry.Grants[alice] or {}
			srt.Registry.Grants[alice][rec.Name] = true
			table.insert(toSend, ds)
		end
		local ServerSession = require(ReplicatedStorage.Packages.Signet.Session.Server)
		ServerSession.SendDefines(srt, session, toSend)
		-- The configured burst limits each queued control record to 16,384 bytes.
		local ctrl = session.Ctrl
		for k = ctrl.Head, ctrl.Count do
			local start = if k == 1 then 0 else ctrl.Ends[k - 1]
			expect(ctrl.Ends[k] - start <= 16384).toBe(true)
		end
		sim.Run(1.0)
		local got = 0
		sim.ServerOf(bundles[1001]).Up.On(function(_, v)
			got = v
		end)
		sim.AsOf(bundles[1001], alice).Up.Fire(99)
		sim.Run(0.5)
		expect(got).toBe(99)
		expect(#sim.Violations(alice)).toBe(0)
	end)
end)
