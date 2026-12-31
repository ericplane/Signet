--!nonstrict
-- A hook can advance the frame while a Low copy waits. Reinitialising the backlog must
-- start it without stall credit.
local rs = game:GetService("ReplicatedStorage")
local jest = require(rs.DevPackages.JestGlobals)
local Buckets = require(script.Parent.Parent.Parent.Helpers.Buckets)
local H = require(script.Parent.Harness)
local Backlog = require(rs.Packages.Signet.Gate.Backlog)
local Net = H.Net
local t = Net.T
local CALMFRAME, CALMAT = H.Slot.CALMFRAME, H.Slot.CALMAT
local bundle = Net.Define("BacklogRestart", {
	Low = Net.ToClient(t.U8, { Priority = "Low", Broadcast = "Never" }),
}, { Audience = "Everyone" })
local track = H.Tracker()
jest.afterEach(track.Cleanup)
local expect, it = jest.expect, jest.it

local function setup(mode)
	local sim = track.Loopback(bundle, {
		Mode = mode,
		Seed = 53,
		Config = { Server = { ClientFlush = "Timer", LowMaxAge = 0.025 } },
	})
	local p = sim.Players[1]
	local c = H.Client(sim, p)
	H.Frames(sim, 35)
	H.StepUntil(sim, function()
		return H.Ready(sim, p) and c.Tab[CALMFRAME] > c.Frame + 6 and c.Tab[CALMAT] > c.FrameNow + 0.12
	end, 70, "idle between sweeps")
	return sim, p, H.Server(sim)
end

for _, mode in H.Modes do
	jest.describe("the frame loop in " .. mode, function()
		it("keeps a Low list copy fresh when a hook advances the simulation", function()
			local sim, p, s = setup(mode)
			local before = s.Frame
			local got = {}
			sim.As(p).Low.On(function(v)
				table.insert(got, v)
			end)
			sim.ServerNet.Use({
				Name = "Advance",
				Outbound = function()
					H.Frames(sim)
				end,
			})
			sim.Server.Low.FireList({ p }, 17)
			expect(s.Frame).toBe(before + 1)
			local rel = s.Sessions[p].Rel
			expect(rel.Born[rel.Head]).toBe(s.FrameNow)
			sim.ServerNet.Flush()
			H.Frames(sim, 3)
			expect({ s.Stats.Security.LowShed, got }).toEqual({ 0, { 17 } })
		end)

		it("starts with no stall credit when Backlog is initialized again", function()
			local sim, p, s = setup(mode)
			local bucket = Buckets(H.PlayerState(sim, p)).Events
			local before = bucket.Credit
			Backlog.Init(s)
			Backlog.DrainAll(s, s.FrameNow + 0.4)
			expect(bucket.Credit).toBe(before)
		end)
	end)
end
