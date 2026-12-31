--!nonstrict
-- A player can leave or join while a send chooses its recipients. Each queued record
-- must reach the right sessions once, even if a callback flushes.

local RS = game:GetService("ReplicatedStorage")
local Jest = require(RS.DevPackages.JestGlobals)
local H = require(script.Parent.Harness)
local Net, t = H.Net, H.Net.T
local it, expect = Jest.it, Jest.expect
local track = H.Tracker()
local action
local bundle = Net.Define("TargetsFollow191b", {
	E = Net.ToClient(
		t.Wrap(t.U8, function(v)
			local f = action
			action = nil
			if f then
				f()
			end
			return v
		end, function(v)
			return v
		end),
		{ Broadcast = "Auto", QueueBeforeReady = true }
	),
	R = Net.ToClient(t.U8),
})
local granted = Net.Define(
	"GrantedFollow191b",
	{ K = Net.ToClient({ id = t.U8, x = t.U8 }, { Delivery = "Latest", LatestKey = "id" }) },
	{ Audience = "Granted" }
)
Jest.afterEach(function()
	action = nil
	track.Cleanup()
end)
local function awaitReady(sim, p)
	H.StepUntil(sim, function()
		return H.Ready(sim, p)
	end, 600, "player ready")
end

it("copies an armed Auto broadcast to a new loading player after the original sole player is removed", function()
	local sim = track.Loopback(bundle, { Mode = "Integrity", Manual = true })
	local p = sim.Players[1]
	awaitReady(sim, p)
	sim.Server.E.FireAll(1)
	sim.Step(3)
	local rt = H.Server(sim)
	local old = rt.Sessions[p]
	local got, added = {}, nil
	action = function()
		sim.RemovePlayer(p)
		added = sim.AddPlayer({ UserId = p.UserId, LoadDelay = 0.1 })
		sim.As(added).E.On(function(v)
			table.insert(got, v)
		end)
	end
	sim.Server.E.FireAll(2)
	awaitReady(sim, added)
	sim.Step(4)
	expect({ added ~= p, rt.Sessions[added] ~= old, got }).toEqual({ true, true, { 2 } })
end)

for _, size in { 5, 20 } do
	it("discards a departed marked session and permits the same user to rejoin with " .. size .. " players", function()
		local sim = track.Loopback(bundle, { Mode = "Off", Players = size, Manual = true })
		for _, who in sim.Players do
			awaitReady(sim, who)
		end
		sim.Step(4)
		local rt = H.Server(sim)
		local p = next(rt.Sessions)
		local q = next(rt.Sessions, p)
		local old = rt.Sessions[p]
		local qGot, newGot = {}, {}
		sim.As(q).R.On(function(v)
			table.insert(qGot, v)
		end)
		sim.Server.R.Fire(p, 1)
		sim.Server.R.Fire(q, 2)
		sim.RemovePlayer(p)
		local new = sim.AddPlayer({ UserId = p.UserId, LoadDelay = 0.1 })
		sim.As(new).R.On(function(v)
			table.insert(newGot, v)
		end)
		sim.ServerNet.Flush()
		awaitReady(sim, new)
		sim.Server.R.Fire(new, 3)
		sim.ServerNet.Flush()
		sim.Step(4)
		expect({ old._Marked, rt.Sessions[new] ~= old, qGot, newGot }).toEqual({ false, true, { 2 }, { 3 } })
	end)
end

it("drops a session that leaves during a scoped walk and sends queued work from a reentrant flush once", function()
	local sim = track.Loopback(bundle, { Mode = "Off", Players = 5 })
	sim.Step(4)
	local rt = H.Server(sim)
	local p = next(rt.Sessions)
	local q = next(rt.Sessions, p)
	local r = next(rt.Sessions, q)
	local old = rt.Sessions[q]
	local got = {}
	sim.As(r).R.On(function(v)
		table.insert(got, v)
	end)
	local oldFire = rt.Transport.FireClient
	local left, nested = false, false
	rt.Transport.FireClient = function(lane, who, frame, ...)
		if lane == "R" and who == p and not left then
			left = true
			sim.RemovePlayer(q)
			sim.Server.R.Fire(r, 3)
			nested = rt.Sched.Walking
			sim.ServerNet.Flush()
		end
		return oldFire(lane, who, frame, ...)
	end
	sim.Server.R.FireList({ p, q }, 1)
	sim.ServerNet.Flush()
	rt.Transport.FireClient = oldFire
	sim.Server.R.Fire(r, 4)
	sim.ServerNet.Flush()
	sim.Step(4)
	expect({ left, nested, old._Marked, got }).toEqual({ true, true, false, { 3, 4 } })
end)

it("marks the current active list for a Granted Latest FireAll after its routing key flushes", function()
	local sim = track.Loopback(bundle, { Mode = "Off", Players = 3, Defines = { granted } })
	local p = sim.Players[1]
	sim.ServerNet.Server.Grant(p, "GrantedFollow191b")
	sim.Step(6)
	local server = sim.ServerOf(granted)
	local client = sim.AsOf(granted, p)
	local frames, got = H.CaptureS2C(sim, p, "U"), {}
	client.K.On(function(v)
		table.insert(got, v.x)
	end)
	local reads = 0
	local v = setmetatable({ x = 9 }, {
		__index = function(_, k)
			if k == "id" then
				reads += 1
				if reads == 2 then
					sim.ServerNet.Flush()
				end
				return 1
			end
		end,
	})
	server.K.FireAll(v)
	sim.ServerNet.Flush()
	local first = #frames
	server.K.FireAll({ id = 1, x = 10 })
	sim.ServerNet.Flush()
	sim.Step(3)
	expect({ reads, first, got }).toEqual({ 2, 1, { 9, 10 } })
end)
