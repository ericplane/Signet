--!nonstrict
-- A converter can suspend a Delta build while another operation changes the value, its
-- overrides or its groups.
local RS = game:GetService("ReplicatedStorage")
local Jest = require(RS.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local it, expect, afterEach = Jest.it, Jest.expect, Jest.afterEach
local Net = Harness.Net
local t = Net.T
local track = Harness.Tracker()
afterEach(track.Cleanup)

local pending
local W = t.Wrap(t.U8, function(n)
	if n == 13 and pending then
		local fn = pending
		pending = nil
		fn()
	end
	return n
end, function(n)
	return n
end, "deltaSuspendedBuilds")
local B = Net.Define("DeltaSuspendedBuilds", {
	V = Net.Value(t.Map(t.U8, t.Struct({ a = W, b = t.String(15) }), 64), { Delta = true, OnInvalid = "Error" }),
})
local function row(x)
	return { a = x, b = tostring(x) }
end
local function rows(x)
	return { row(x), row(2), row(3) }
end
local function setup()
	local sim = track.Loopback(B, { Players = 2, Mode = "Off" })
	local p, q = sim.Players[1], sim.Players[2]
	local v = sim.Server.V
	v.Set(rows(1))
	sim.Step(3)
	return sim, v, p, q
end
local function suspend(fn)
	pending = coroutine.yield
	local co = coroutine.create(fn)
	assert(coroutine.resume(co))
	assert(coroutine.status(co) == "suspended", "the build waits")
	return function()
		return (coroutine.resume(co))
	end
end
it("clears and replaces an override during a suspended SetFor", function()
	local sim, v, p, q = setup()
	v.SetFor(p, rows(6))
	sim.Step(2)
	local resume = suspend(function()
		v.SetFor(p, rows(13))
	end)
	v.ClearFor(p)
	v.SetFor(p, rows(21))
	sim.Step(2)
	expect(sim.As(p).V.Get()).toEqual(rows(21))
	assert(resume())
	sim.Step(2)
	expect(v.GetFor(p)).toEqual(rows(13))
	expect(sim.As(p).V.Get()).toEqual(rows(13))
	expect(sim.As(q).V.Get()).toEqual(rows(1))
end)
it("destroys the target group during a suspended PatchForGroup", function()
	local sim, v, p, q = setup()
	local g = sim.ServerNet.Group("DeltaSuspendedGone")
	g:Add(p)
	v.SetForGroup(g, rows(6))
	sim.Step(2)
	local resume = suspend(function()
		v.PatchForGroup(g, { row(13) })
	end)
	g:Destroy()
	v.Set(rows(21))
	sim.Step(2)
	local ok = resume()
	sim.Step(2)
	expect(v.GetFor(p)).toEqual(rows(21))
	expect(sim.As(p).V.Get()).toEqual(rows(21))
	expect(sim.As(q).V.Get()).toEqual(rows(21))
	expect(ok).toBe(true)
end)
it("keeps a nested edit when the outer Patch throws", function()
	local sim, v, p, q = setup()
	pending = function()
		v.Patch({ [2] = row(99), [5] = row(5) }, { 3 })
		error("outer throw", 0)
	end
	local ok = pcall(v.Patch, { row(13) })
	local expectMap = { [1] = row(1), [2] = row(99), [5] = row(5) }
	expect(ok).toBe(false)
	sim.Step(2)
	expect(v.Get()).toEqual(expectMap)
	expect(sim.As(p).V.Get()).toEqual(expectMap)
	expect(sim.As(q).V.Get()).toEqual(expectMap)
	v.Patch({ [1] = row(7), [3] = row(3) }, { 5 })
	sim.Step(2)
	expect(sim.As(p).V.Get()).toEqual({ row(7), row(99), row(3) })
end)
it("finishes a suspended Set whose base image a newer Set replaced before any player held it", function()
	local sim, v, p, q = setup()
	v.Set(rows(6))
	local resume = suspend(function()
		v.Set(rows(13))
	end)
	v.Set(rows(21))
	expect(resume()).toBe(true)
	sim.Step(2)
	expect(v.Get()).toEqual(rows(13))
	expect(sim.As(p).V.Get()).toEqual(rows(13))
	expect(sim.As(q).V.Get()).toEqual(rows(13))
end)
it("resumes two Sets in reverse order with an intervening patch and a late join", function()
	local sim, v, p, q = setup()
	local resume = suspend(function()
		v.Set(rows(13))
	end)
	local newer = rows(13)
	newer[3] = row(22)
	local resumeNew = suspend(function()
		v.Set(newer)
	end)
	v.Patch({ [2] = row(17) })
	sim.Step(2)
	assert(resumeNew())
	sim.Step(2)
	expect(sim.As(p).V.Get()).toEqual(newer)
	assert(resume())
	sim.Step(2)
	expect(sim.As(p).V.Get()).toEqual(rows(13))
	expect(sim.As(q).V.Get()).toEqual(rows(13))
	local late = sim.AddPlayer()
	sim.Step(10)
	expect(sim.As(late).V.Get()).toEqual(rows(13))
end)
for name, first in
	{
		["changes a row the other also changes"] = { row(13), row(2), row(50) },
		["removes and inserts rows"] = { [2] = row(13), [3] = row(50), [7] = row(7) },
	}
do
	it(`a build that finishes leaves alone what a suspended one still compares with: it {name}`, function()
		local sim, v, p, q = setup()
		local resume = suspend(function()
			v.Set(first)
		end)
		local own = { row(13), row(2), row(50) }
		local resumeOwn = suspend(function()
			v.SetFor(p, own)
		end)
		assert(resume())
		assert(resumeOwn())
		sim.Step(2)
		expect(sim.As(p).V.Get()).toEqual(own)
		expect(sim.As(q).V.Get()).toEqual(first)
		v.Patch({ [9] = row(9) }, { 2 })
		v.PatchFor(p, { [3] = row(51) }, { 1 })
		sim.Step(2)
		first = table.clone(first)
		first[9], first[2] = row(9), nil
		expect(sim.As(p).V.Get()).toEqual({ [2] = row(2), [3] = row(51) })
		expect(sim.As(q).V.Get()).toEqual(first)
	end)
end
it("an override made from everyone's map keeps its rows while that map's come and go", function()
	local sim, v, p, q = setup()
	v.SetFor(p, { row(1), row(2), row(30) })
	v.Patch({ [9] = row(9), [5] = row(5) }, { 1 })
	v.SetFor(p, { [2] = row(2), [3] = row(31), [4] = row(4) })
	v.Patch({ [1] = row(1) }, { 9, 2 })
	sim.Step(2)
	expect(sim.As(p).V.Get()).toEqual({ [2] = row(2), [3] = row(31), [4] = row(4) })
	expect(sim.As(q).V.Get()).toEqual({ [1] = row(1), [3] = row(3), [5] = row(5) })
end)
-- When every row changes, the image keeps no comparison base. Subsequent builds encode
-- the whole map.
local function changedThroughout()
	local sim, v, p, q = setup()
	local map = {}
	for round = 1, 2 do
		for id = 1, 20 do
			map[id] = row(20 * round + id)
		end
		v.Set(table.clone(map))
	end
	sim.Step(2)
	return sim, v, p, q, map
end
it("two whole builds of such a map may insert the same row", function()
	local sim, v, p, q, map = changedThroughout()
	map[1], map[40] = row(13), row(40)
	local resume = suspend(function()
		v.Set(map)
	end)
	local own = table.clone(map)
	own[2] = row(99)
	local resumeOwn = suspend(function()
		v.SetFor(p, own)
	end)
	assert(resume())
	assert(resumeOwn())
	sim.Step(2)
	expect(sim.As(p).V.Get()).toEqual(own)
	expect(sim.As(q).V.Get()).toEqual(map)
end)
it("an override of such a map keeps its rows while everyone's come and go", function()
	local sim, v, p, q, map = changedThroughout()
	local own = table.clone(map)
	own[2] = row(99)
	v.SetFor(p, own)
	v.Patch({ [1] = row(1) })
	v.Patch({ [30] = row(30) }, { 3, 4 })
	v.PatchFor(p, { [5] = row(98) })
	sim.Step(2)
	own[5] = row(98)
	map[1], map[30], map[3], map[4] = row(1), row(30), nil, nil
	expect(sim.As(p).V.Get()).toEqual(own)
	expect(sim.As(q).V.Get()).toEqual(map)
end)
it("a Set that changes every row finishes while an override that adds the same row waits", function()
	local sim, v, p, q = setup()
	local base, map = rows(1), {}
	for id = 1, 30 do
		base[id], map[id] = base[id] or row(20 + id), row(60 + id)
	end
	v.Set(base)
	sim.Step(2)
	local own = table.clone(base)
	own[1], own[40] = row(13), row(41)
	map[1], map[40] = row(13), row(42)
	local resume = suspend(function()
		v.Set(map)
	end)
	local resumeOwn = suspend(function()
		v.SetFor(p, own)
	end)
	assert(resume())
	assert(resumeOwn())
	sim.Step(2)
	expect(sim.As(p).V.Get()).toEqual(own)
	expect(sim.As(q).V.Get()).toEqual(map)
end)
it("a build whose coroutine is closed holds up nobody's snapshots", function()
	local sim, v, p = setup()
	local Delta = require(RS.Packages.Signet.Codec.Delta)
	pending = coroutine.yield
	local co = coroutine.create(function()
		v.Patch({ row(13) })
	end)
	assert(coroutine.resume(co))
	expect(Delta.InFlight).toBe(1)
	assert(coroutine.close(co))
	v.Patch({ [2] = row(5) })
	expect(Delta.InFlight).toBe(0)
	sim.Step(2)
	expect(sim.As(p).V.Get()).toEqual({ row(1), row(5), row(3) })
end)
