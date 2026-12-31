--!nonstrict
-- A send from a reloaded plan's converter joins the flush that encodes the value.
local RS = game:GetService("ReplicatedStorage")
local Jest = require(RS.DevPackages.JestGlobals)
local H = require(script.Parent.Harness)
local it, expect, afterEach = Jest.it, Jest.expect, Jest.afterEach
local Net = H.Net
local t = Net.T
local track = H.Tracker()
afterEach(track.Cleanup)

local function define(hook)
	local field = t.Wrap(t.U8, function(v)
		if v == 0 then
			hook()
		end
		return v
	end, function(n)
		return n
	end, "ReloadedPlanSend")
	return Net.Define("ReloadedPlanSend", {
		Map = Net.Value(t.Map(t.U8, t.Struct({ a = field, b = t.String(8) }), 64), { Delta = true }),
		R = Net.ToClient(t.U8, { Hot = true }),
		U = Net.ToClient(t.U8, { Delivery = "Latest" }),
	})
end
for _, lane in { "R", "U" } do
	it("includes the " .. lane .. " send from the zero converter of a matching reloaded plan", function()
		local sim = track.Loopback(define(function() end), { Mode = "Off", Players = 1 })
		local rt, p = H.Server(sim), sim.Players[1]
		sim.Server.Map.Set({ { a = 3, b = "three" }, { a = 4, b = "four" } })
		sim.Step(3)
		sim.Server.Map.Patch({ { a = 7, b = "seven" } })
		local armed, calls, face = false, 0, nil
		local rec = H.Internal.BundleRecord(define(function()
			if armed then
				armed = false
				calls += 1
				face[lane].Fire(p, 41)
			end
		end))
		H.Internal.Runtime.Register(rt, rec)
		face = H.Internal.Faces.Build(rt, rec, "Server")
		local got = {}
		sim.As(p)[lane].On(function(v)
			table.insert(got, { v, sim.As(p).Map.Get()[1].a })
		end)
		local r = H.CaptureS2C(sim, p, "R")
		local u = H.CaptureS2C(sim, p, "U")
		armed = true
		sim.ServerNet.Flush()
		armed = false
		local nR, nU = #r, #u
		if lane == "U" then
			face.U.Fire(p, 42)
		end
		sim.ServerNet.Flush()
		sim.Step(3)
		local expected = if lane == "U"
			then { 1, 1, 1, 1, 2, { { 41, 7 }, { 42, 7 } } }
			else { 1, 1, 0, 1, 0, { { 41, 7 } } }
		expect({ calls, nR, nU, #r, #u, got }).toEqual(expected)
	end)
end
