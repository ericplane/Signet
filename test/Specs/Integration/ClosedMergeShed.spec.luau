--!nonstrict
-- A closed priority merge reports each loss in the order set by priority and age. The
-- first report can change which record goes next.
local RS = game:GetService("ReplicatedStorage")
local Jest = require(RS.DevPackages.JestGlobals)
local H = require(script.Parent.Harness)
local it, expect, afterEach = Jest.it, Jest.expect, Jest.afterEach
local Net = H.Net
local t = Net.T
local track = H.Tracker()
afterEach(track.Cleanup)

local B = Net.Define("ClosedMergeShed", {
	Drain = Net.ToClient(t.Buffer(17000)),
	Old = Net.ToClient(t.Unknown(900), { Delivery = "Latest", Priority = "Normal" }),
	New = Net.ToClient(t.Unknown(900), { Delivery = "Latest", Priority = "High" }),
})
local function large()
	local list = {}
	for i = 1, 60 do
		list[i] = {}
	end
	return list
end
local function probe(refire)
	local sim = track.Loopback(B, {
		Mode = "Off",
		Config = {
			Server = {
				OutboundBurst = 16,
				OutboundBytesPerSecond = 1024,
				Limits = { MaxRelFrame = 256 },
			},
		},
	})
	sim.Step(4)
	local p, rt = sim.Players[1], H.Server(sim)
	local s = H.Session(sim, p)
	sim.Server.Drain.Fire(p, buffer.create(16368))
	sim.Server.Old.Fire(p, string.rep("a", 800))
	sim.ServerNet.Flush()
	H.Frames(sim, 5)
	local meta = rt.Sched.Datagram.Meta[s.Latest]
	assert(meta.Over and #meta.Pending[2] == 1, "an older normal slot waits")
	sim.Server.Old.Fire(p, large())
	sim.Server.New.Fire(p, large())
	local room = require(RS.Packages.Signet.Sched.Budget).Room(rt, s, rt.FrameNow)
	sim.Server.Drain.Fire(p, buffer.create(room - 4))
	local seq = {}
	local base = sim.ServerNet.Stats().Security.DgramShed
	assert(rt.PlayerStates[p].Drops == nil, "nothing lost so far")
	rt.PlayerStates[p].Drops = setmetatable({}, {
		__newindex = function(drops, path, list)
			rawset(drops, path, list)
			local defs = sim.ServerNet.Stats().Definitions
			table.insert(seq, { defs["ClosedMergeShed.Old"].Dropped.Shed, defs["ClosedMergeShed.New"].Dropped.Shed })
			if refire and #seq == 1 then
				sim.Server.New.Fire(p, 31)
			end
		end,
	})
	sim.ServerNet.Flush()
	return seq, sim.ServerNet.Stats().Security.DgramShed - base
end

it("reports the older Normal slot first on a closed unicast priority merge", function()
	local seq = probe(false)
	expect(seq).toEqual({ { 1, 0 }, { 1, 1 } })
end)

it("lets a send during the first report replace the second oversized record before its turn", function()
	local _, drops = probe(true)
	expect(drops).toBe(1)
end)
