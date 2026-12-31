--!nonstrict
-- After a reload existing Latest slots keep their priority. Only a new key
-- uses the new priority.
local RS = game:GetService("ReplicatedStorage")
local Jest = require(RS.DevPackages.JestGlobals)
local H = require(script.Parent.Harness)
local Net, t = H.Net, H.Net.T
local it, expect = Jest.it, Jest.expect
local track = H.Tracker()
Jest.afterEach(track.Cleanup)
local shape = t.Struct({ id = t.U8, x = t.U8 })
for _, from in { "High", "Low" } do
	it("keeps the priority of pending and idle slots and uses the new priority for a new key after " .. from, function()
		local to = if from == "Low" then "High" else "Low"
		local function define(prio)
			return Net.Define(
				"LatestDeep191b",
				{ E = Net.ToClient(shape, { Delivery = "Latest", LatestKey = "id", Priority = prio }) }
			)
		end
		local orig = define(from)
		local sim = track.Loopback(orig, { Mode = "Off" })
		local rt = H.Server(sim)
		sim.Server.E.FireAllEach({ { id = 1, x = 1 }, { id = 2, x = 1 }, { id = 3, x = 1 } })
		sim.Step(3)
		sim.Server.E.FireAll({ id = 1, x = 2 }) -- pending across the reload
		local cur = H.Internal.BundleRecord(define(to))
		H.Internal.Runtime.Register(rt, cur)
		local api = H.Internal.Faces.Build(rt, cur, "Server")
		api.E.FireAllEach({
			{ id = 1, x = 3 },
			{ id = 2, x = 3 },
			{ id = 4, x = 3 },
			{ id = 3, x = 3 },
			{ id = 2, x = 4 },
		})
		local slots = rt.Sched.VLatest
		local meta = rt.Sched.Datagram.Meta[slots]
		local present = {}
		local prio = H.Const.Prio
		for i, queue in meta.Pending do
			for _, slot in queue do
				expect(present[slot.Key]).toBeNil()
				present[slot.Key] = { i, slot.Prio, buffer.readu8(slot.Buf, slot.Len - 1) }
			end
		end
		expect(present).toEqual({
			{ prio[from], prio[from], 3 },
			{ prio[from], prio[from], 4 },
			{ prio[from], prio[from], 3 },
			{ prio[to], prio[to], 3 },
		})
	end)
end
