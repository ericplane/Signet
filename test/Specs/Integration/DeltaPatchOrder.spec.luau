--!nonstrict
-- Patch compares and encodes rows in key order. Code in an earlier row can change a
-- later row before the comparison.
local RS = game:GetService("ReplicatedStorage")
local Jest = require(RS.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local describe, it, expect, afterEach = Jest.describe, Jest.it, Jest.expect, Jest.afterEach
local Net = Harness.Net
local t = Net.T
local track = Harness.Tracker()
afterEach(track.Cleanup)

local hook
local Wrapped = t.Wrap(t.U8, function(v)
	if hook and v == 13 then
		local f = hook
		hook = nil
		f()
	end
	return v
end, function(v)
	return v
end, "deltaPatchOrder")
local B = Net.Define("DeltaPatchOrder", {
	Drop = Net.Value(
		t.Map(t.U8, t.Struct({ a = Wrapped, b = t.String(10) }), 64),
		{ Delta = true, OnInvalid = "Drop" }
	),
	Map = Net.Value(t.Map(t.U8, t.Struct({ a = t.U8, b = t.String(10) }), 64), { Delta = true, OnInvalid = "Error" }),
	Conv = Net.Value(
		t.Map(t.U8, t.Struct({ a = Wrapped, b = t.String(10) }), 64),
		{ Delta = true, OnInvalid = "Error" }
	),
})
local function row(a, b)
	return { a = a, b = b or "ok" }
end
local function start(member, scope)
	local sim = track.Loopback(B, { Mode = "Off" })
	local p = sim.Players[1]
	local v = sim.Server[member]
	local old = { row(1), row(2) }
	local patch
	if scope == "everyone" then
		v.Set(old)
		patch = v.Patch
	elseif scope == "player" then
		v.SetFor(p, old)
		patch = function(...)
			return v.PatchFor(p, ...)
		end
	else
		local g = sim.ServerNet.Group("DeltaPatchOrderGroup")
		g:Add(p)
		v.SetForGroup(g, old)
		patch = function(...)
			return v.PatchForGroup(g, ...)
		end
	end
	sim.Step(2)
	expect(sim.As(p)[member].Get()[2].a).toBe(2)
	return sim, v, p, patch
end
describe("a Patch's later rows, changed by an earlier row's code", function()
	for _, scope in { "everyone", "player", "group" } do
		it("sees a later plain row changed by the first row's getter on " .. scope, function()
			local sim, v, p, patch = start("Map", scope)
			local later = row(2)
			local first = setmetatable({ b = "ok" }, {
				__index = function()
					later.a, later.b = 42, "new"
					return 13
				end,
			})
			patch({ first, later })
			sim.Step(2)
			expect(v.GetFor(p)[2]).toEqual(row(42, "new"))
			expect(sim.As(p).Map.Get()[1]).toEqual(row(13))
			expect(sim.As(p).Map.Get()[2]).toEqual(row(42, "new"))
		end)
	end
	it("sees a later plain row changed by the first row's converter", function()
		local sim, v, p, patch = start("Conv", "everyone")
		local later = row(2)
		hook = function()
			later.a = 42
		end
		patch({ row(13), later })
		sim.Step(2)
		expect(v.Get()[2].a).toBe(42)
		expect(sim.As(p).Conv.Get()[2].a).toBe(42)
	end)
	it("refuses a later row made invalid in a converter", function()
		local sim, v, p, patch = start("Conv", "everyone")
		local later = row(2)
		hook = function()
			later.a = 999
		end
		local ok = pcall(patch, { row(13), later })
		sim.Step(2)
		expect({ ok, v.Get()[2].a, sim.As(p).Conv.Get()[1].a }).toEqual({ false, 2, 1 })
	end)
	it("observes a plain row after resuming the first converter", function()
		local sim, _, p, patch = start("Conv", "everyone")
		local later = row(2)
		hook = function()
			coroutine.yield()
		end
		local co = coroutine.create(function()
			patch({ row(13), later })
		end)
		assert(coroutine.resume(co))
		expect(coroutine.status(co)).toBe("suspended")
		later.b = "updated"
		assert(coroutine.resume(co))
		sim.Step(2)
		expect(sim.As(p).Conv.Get()[2].b).toBe("updated")
	end)
end)

it("preserves Drop accounting when a later row becomes invalid", function()
	local sim, v, p, patch = start("Drop", "everyone")
	local later = row(2)
	local function counters()
		local stats = sim.ServerNet.Stats().Definitions["DeltaPatchOrder.Drop"]
		return { stats.Sent, stats.DroppedByReason[Harness.Const.Drop.Invalid] or 0 }
	end
	local before = counters()
	local logs = Harness.Logs()
	hook = function()
		later.a = 999
	end
	patch({ row(13), later })
	logs.Stop()
	sim.Step(2)
	local after = counters()
	expect({
		after[1] - before[1],
		after[2] - before[2],
		#logs.Find("SEND_INVALID"),
		v.Get()[2].a,
		sim.As(p).Drop.Get()[1].a,
	}).toEqual({ 0, 1, 1, 2, 1 })
end)
it("does not mark a no-op as sent when an earlier getter restores a later row", function()
	local sim, v, p, patch = start("Map", "everyone")
	local stats = function()
		return sim.ServerNet.Stats().Definitions["DeltaPatchOrder.Map"].Sent
	end
	local later = row(42)
	local first = setmetatable({ b = "ok" }, {
		__index = function()
			later.a = 2
			return 1
		end,
	})
	local before = stats()
	local frames = Harness.CaptureS2C(sim, p, "R")
	patch({ first, later })
	sim.Step(2)
	expect({ v.Get()[2].a, stats() - before, #frames }).toEqual({ 2, 0, 0 })
end)
