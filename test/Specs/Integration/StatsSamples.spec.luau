--!nonstrict
-- Stats.Init allocates storage for each sample ring so the first sampled Heartbeat's
-- GcKb excludes the sampler's own buffer.
local RS = game:GetService("ReplicatedStorage")
local Jest = require(RS.DevPackages.JestGlobals)
local H = require(script.Parent.Harness)
local Net, t, root = H.Net, H.Net.T, RS.Packages.Signet
local it, expect, tracker = Jest.it, Jest.expect, H.Tracker()
Jest.afterEach(tracker.Cleanup)

local Flush = require(root.Sched.Flush)
local Stats = require(root.Features.Stats)
local def = Net.Define("StatsSamples", { Ping = Net.ToClient(t.U8) })

for _, realm in { "Server", "Client" } do
	it(`gives every {realm} sample ring its own storage before the first sample`, function()
		local sim = tracker.Loopback(def, { Mode = "Off" })
		local rt = if realm == "Server" then H.Server(sim) else H.Client(sim, sim.Players[1])
		local kept, beat, sampleIn = rt.Stats, rt.Sched.Beat, rt.Sched.SampleIn
		Stats.Init(rt)
		local rings = rt.Stats.Samples
		local before = { rings.FlushMs.Values, rings.DecodeMs.Values, rings.GcKb.Values }
		local ok, why = pcall(function()
			expect({ buffer.len(before[1]), buffer.len(before[2]), buffer.len(before[3]) }).toEqual({
				4096,
				4096,
				4096,
			})
			expect({ before[1] ~= before[2], before[2] ~= before[3], before[1] ~= before[3] }).toEqual({
				true,
				true,
				true,
			})
			rt.Sched.Beat = function()
				return true
			end
			rt.Sched.SampleIn = 1
			-- An idle runtime skips the next Beat.
			rt.Sched.Dirty = true
			Flush.Heartbeat(rt, 1 / 60)
			expect({ rings.FlushMs.Count, rings.GcKb.Count }).toEqual({ 1, 1 })
			expect({ rings.FlushMs.Values == before[1], rings.GcKb.Values == before[3] }).toEqual({ true, true })
		end)
		rt.Stats, rt.Sched.Beat, rt.Sched.SampleIn = kept, beat, sampleIn
		if not ok then
			error(why, 0)
		end
	end)
end
