--!nonstrict
-- A single dirty value can leave during a nested flush. Other cases check writes to an
-- idle V slot, a suspended encode and records sharing the first R frame.
local RS = game:GetService("ReplicatedStorage")
local Jest = require(RS.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local it, expect, afterEach = Jest.it, Jest.expect, Jest.afterEach
local Net = Harness.Net
local Runtime = Harness.Internal.Runtime
local t = Net.T
local track = Harness.Tracker()
afterEach(track.Cleanup)

local Signet = RS.Packages.Signet
local Datagram = require(Signet.Sched.Datagram)
local function checked(replaceTable, key, wrapper, run)
	local saved = replaceTable[key]
	replaceTable[key] = wrapper(saved)
	local ok, err = pcall(run)
	replaceTable[key] = saved
	assert(ok, err)
end
it("a reloaded checked struct writes over an idle V slot with refs", function()
	local function define(field)
		return Net.Define(
			"SoleValueReload",
			{ E = Net.ToClient({ id = t.U8, x = field }, { Delivery = "Latest", LatestKey = "id" }) }
		)
	end
	local sim = track.Loopback(define(t.AnyInstance), { Mode = "Off" })
	local rt = Harness.Server(sim)
	sim.Server.E.FireAllEach({ { id = 1, x = workspace }, { id = 2, x = workspace } })
	sim.Step(3)
	local current = Harness.Internal.BundleRecord(define(t.U32))
	Runtime.Register(rt, current)
	local api = Harness.Internal.Faces.Build(rt, current, "Server")
	local seen = {}
	checked(Datagram, "WriteRun", function(original)
		return function(r, slots, ms, w, codec, id, items, i, n)
			local slot = r.Sched.Datagram.Meta[slots].Tokens[ms][2]
			local before = { slot.RefN, slot.Sent, slot._Pending, buffer.len(slot.Buf), slot.Refs[1] == workspace }
			local j, amount = original(r, slots, ms, w, codec, id, items, i, n)
			seen = { i, j, not not codec._Checked, before, slot.RefN, slot.Refs[1] == nil }
			return j, amount
		end
	end, function()
		api.E.FireAllEach({ { id = 1, x = 8 }, { id = 2, x = 9 } })
	end)
	expect(seen).toEqual({ 2, 3, true, { 1, false, false, 67, true }, 0, true })
end)

local yieldNow = false
local B = Net.Define("SoleValueReach", {
	N = Net.Value(t.U8, { Default = 1 }),
	Big = Net.ToClient(t.Buffer(50000)),
	E = Net.ToClient(t.Wrap(t.U8, function(n)
		if yieldNow then
			yieldNow = false
			coroutine.yield()
		end
		return n
	end, function(n)
		return n
	end)),
	New = Net.ToClient(t.U8, { Delivery = "Latest" }),
})
it("a transport calls Flush while a sole dirty value is being sent", function()
	local sim = track.Loopback(B, { Mode = "Off" })
	local rt = Harness.Server(sim)
	local p = sim.Players[1]
	local got = {}
	sim.As(p).New.On(function(v)
		table.insert(got, v)
	end)
	local during = {}
	checked(rt.Transport, "FireClient", function(original)
		return function(lane, who, ...)
			if lane == "R" and who == p then
				during = { rt.Sched.Pay.N > 0 }
				sim.Server.New.Fire(p, 19)
				sim.ServerNet.Flush()
				table.insert(during, Datagram.PendingCount(rt, rt.Sessions[p].Latest))
			end
			return original(lane, who, ...)
		end
	end, function()
		sim.Server.N.Set(41)
		sim.ServerNet.Flush()
	end)
	sim.Server.New.Fire(p, 20)
	sim.ServerNet.Flush()
	sim.Step(3)
	expect({ during, got, sim.As(p).N.Get() }).toEqual({ { true, 1 }, { 20 }, 41 })
end)

it("an earlier backlog callback starts an encode that yields in the same pass", function()
	local sim = track.Loopback(B, {
		Mode = "Off",
		Players = 2,
		Config = {
			Server = {
				OutboundBurst = 65536,
				OutboundBytesPerSecond = 65536,
				BacklogSoft = 65536,
				BacklogHard = 1048576,
			},
		},
	})
	sim.Step(4)
	local rt = Harness.Server(sim)
	local p = next(rt.Sessions)
	local q = next(rt.Sessions, p)
	local thread
	local c = sim.ServerNet.Server.OnBacklog(function(who)
		if who == p and not thread then
			yieldNow = true
			thread = coroutine.create(function()
				sim.Server.E.Fire(p, 23)
			end)
			assert(coroutine.resume(thread))
		end
	end)
	for _ = 1, 8 do
		sim.Server.Big.Fire(p, buffer.create(49152))
	end
	sim.Server.N.SetFor(q, 88)
	sim.ServerNet.Flush()
	c:Disconnect()
	local state = coroutine.status(thread)
	assert(coroutine.resume(thread))
	sim.Step(4)
	expect(state).toBe("suspended")
	expect(sim.As(q).N.Get()).toBe(88)
end)

local late = Net.Define(
	"SoleValueHeld",
	{ Tell = Net.ToClient(t.U16, { Hot = true }), Level = Net.Value(t.U8, { Default = 1 }) }
)
it("a sole late-acked U8 and a held U16 share the first R frame", function()
	local sim = track.Loopback(B, { Mode = "Off", Players = 1, Defines = {} })
	local rt = Harness.Server(sim)
	local p = sim.Players[1]
	local rec = Harness.Internal.BundleRecord(late)
	local ds = Runtime.Register(rt, rec)
	sim.Step(3)
	local srv = Harness.Internal.Faces.Build(rt, rec, "Server")
	srv.Level.Set(71)
	srv.Tell.Fire(p, 322)
	Harness.Frames(sim, 2)
	assert(rt.PlayerStates[p].Holds[ds] ~= nil, "the event is held")
	local client = Harness.Client(sim, p)
	local frames = Harness.CaptureS2C(sim, p, "R")
	Runtime.Register(client, rec)
	local face = Harness.Internal.Faces.Build(client, rec, "Client")
	local got = {}
	face.Tell.On(function(v)
		table.insert(got, { face.Level.Get(), v })
	end)
	Harness.StepUntil(sim, function()
		return #got > 0
	end, 80, "held event")
	expect(got).toEqual({ { 71, 322 } })
	expect(buffer.len(frames[1])).toBe(5)
end)
