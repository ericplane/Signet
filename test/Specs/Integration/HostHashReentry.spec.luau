--!nonstrict
-- A reliable record can join the queue while the host hashes the previous frame. The
-- next flush must still find it.
local RS = game:GetService("ReplicatedStorage")
local Jest = require(RS.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local it, expect, afterEach = Jest.it, Jest.expect, Jest.afterEach
local Net = Harness.Net
local t = Net.T
local track = Harness.Tracker()
afterEach(track.Cleanup)

local B = Net.Define("HostHashReentry", {
	Big = Net.ToClient(t.Buffer(4096)),
	Small = Net.ToClient(t.U8, { Hot = true }),
	Value = Net.Value(t.U8),
})
it("retains a reliable append during the previous record's host hash", function()
	local sim = track.Loopback(B, Harness.SignedS2C({ Players = 2 }))
	sim.Step(4)
	local rt = Harness.Server(sim)
	for _ = 1, 60 do
		if rt.Sched.Active[1] == nil then
			-- Both players have drained, leaving neither marked.
			break
		end
		sim.Step(1)
	end
	local p = next(rt.Sessions)
	local q = next(rt.Sessions, p)
	local got = {}
	sim.As(p).Big.On(function(b)
		table.insert(got, buffer.len(b))
	end)
	sim.As(p).Small.On(function(v)
		table.insert(got, v)
	end)
	local hash = rt.Crypto.Blake3
	local hits = 0
	-- The walk follows queue order, so queue p first to make its frame
	-- the first one hashed.
	sim.Server.Big.Fire(p, buffer.create(2048))
	sim.Server.Value.SetFor(q, 99)
	rt.Crypto.Blake3 = function(b)
		if hits == 0 then
			hits += 1
			sim.Server.Small.Fire(p, 41)
		end
		return hash(b)
	end
	local ok, err = pcall(sim.ServerNet.Flush)
	rt.Crypto.Blake3 = hash
	assert(ok, err)
	expect(hits).toBe(1)
	sim.ServerNet.Flush()
	sim.Step(4)
	expect(sim.As(q).Value.Get()).toBe(99)
	expect(got).toEqual({ 2048, 41 })
end)
