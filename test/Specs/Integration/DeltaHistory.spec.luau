--!nonstrict
-- The owner's Delta history must encode to the same bytes as
-- independently built images.
local RS = game:GetService("ReplicatedStorage")
local Jest = require(RS.DevPackages.JestGlobals)
local H = require(script.Parent.Harness)
local it, expect, afterEach = Jest.it, Jest.expect, Jest.afterEach
local Net = H.Net
local t = Net.T
local track = H.Tracker()
afterEach(track.Cleanup)

local Delta = require(RS.Packages.Signet.Codec.Delta)
local Writer = require(RS.Packages.Signet.Codec.Writer)
local Bundle = Net.Define("DeltaHistory", {
	M = Net.Value(t.Map(t.U8, t.String(32), 128), { Delta = true, OnInvalid = "Error" }),
	A = Net.Value(t.Array(t.U32, 128), { Delta = true, OnInvalid = "Error" }),
})
local function setup()
	local sim = track.Loopback(Bundle, { Mode = "Off", Players = 2 })
	local a, m = {}, {}
	for i = 1, 40 do
		a[i], m[i] = i, tostring(i)
	end
	sim.Server.M.Set(table.clone(m))
	sim.Server.A.Set(table.clone(a))
	sim.Step(3)
	return sim, a, m
end
for _, other in { false, true } do
	it("map iterator around a swap, with other-line encode first = " .. tostring(other), function()
		local sim, a, data = setup()
		local p, q = sim.Players[1], sim.Players[2]
		local V = sim.Server.M
		local reads = 0
		data[8], data[7], data[45] = "hello", nil, "new"
		local mt = {
			__index = data,
			__iter = function()
				reads += 1
				local first = true
				return function(_, key)
					if first and reads == 2 then
						first = false
						coroutine.yield()
					end
					return next(data, key)
				end
			end,
		}
		local th = coroutine.create(function()
			V.Set(setmetatable({}, mt))
		end)
		assert(coroutine.resume(th))
		expect(coroutine.status(th)).toBe("suspended")
		if other then
			sim.Server.A.Set(a)
		end
		V.Patch({ [5] = "mid", [66] = "other" }, { 4 })
		V.PatchFor(p, { [2] = "private" })
		sim.Step(2)
		expect(sim.As(q).M.Get()[66]).toBe("other")
		local ok, err = coroutine.resume(th)
		assert(ok, err)
		sim.Step(2)
		expect(sim.As(q).M.Get()).toEqual(data)
		expect(sim.As(p).M.Get()[2]).toBe("private")
		V.ClearFor(p)
		sim.Step(2)
		expect(sim.As(p).M.Get()).toEqual(data)
	end)
end
it("keeps the previous value after a rawset error after building the patch", function()
	local sim, _, data = setup()
	local p = sim.Players[1]
	local V = sim.Server.M
	local ok = pcall(V.Patch, { [6] = "rejected" }, { 0 / 0 })
	expect(ok).toBe(false)
	local late = sim.AddPlayer()
	sim.Step(6)
	expect(sim.As(late).M.Get()).toEqual(data)
	V.Patch({ [7] = "ok" })
	data[7] = "ok"
	sim.Step(2)
	expect(sim.As(p).M.Get()).toEqual(data)
	expect(sim.As(late).M.Get()).toEqual(data)
end)
it("an array length read can run nested Sets", function()
	local sim, a = setup()
	local p = sim.Players[1]
	local V = sim.Server.A
	local array = table.clone(a)
	array[1] = 4294967295
	local reads = 0
	V.Set(setmetatable(array, {
		__len = function()
			reads += 1
			for j = 1, 17 do
				local copy = table.clone(a)
				copy[2] = j
				V.Set(copy)
			end
			sim.ServerNet.Flush()
			return 40
		end,
	}))
	sim.Step(2)
	a[1] = 4294967295
	expect(reads).toBe(1)
	expect(sim.As(p).A.Get()).toEqual(a)
end)

-- Start with an all-Whole image and an empty numeric buffer. Compare old images with
-- each other too, including links materialised inside the history.
for _, n in { 0, 1, 23, 24, 25, 49 } do
	it("old and current record bytes, " .. n .. " fields", function()
		local schema = {}
		for f = 1, n do
			schema["f" .. f] = if f % 3 == 0 then t.Optional(t.String(10)) elseif f % 3 == 1 then t.U32 else t.F64
		end
		local node = if n == 0 then t.String(10) else t.Struct(schema)
		local plan = Delta.Plan(t.Map(t.U16, node, 128), "R199")
		local scratch = Writer.NewStream()
		local function row(i)
			if n == 0 then
				return tostring(i)
			end
			local r = {}
			for f = 1, n do
				r["f" .. f] = if f % 3 == 0
					then (if i % 2 == 0 then nil else tostring(i))
					elseif f % 3 == 1 then (i * 67108863 + f) % 4294967296
					else (if i % 3 == 0 then -0 else i + f / 3)
			end
			return r
		end
		local data = {}
		for i = 1, 49 do
			data[i] = row(i)
		end
		local a, b = {}, {}
		local owner = {}
		local function check(i, j)
			local ca, cb = Delta.Encode(plan, a[i], a[j]), Delta.Encode(plan, b[i], b[j])
			assert(buffer.tostring(ca.Buf) == buffer.tostring(cb.Buf), "different record " .. i .. " to " .. j)
		end
		for ver = 1, 40 do
			local p, rm = {}, {}
			if ver > 1 then
				local id = 2 + (ver % 11)
				p[id] = row(ver + 40)
				if ver % 3 == 0 then
					p[17] = row(ver * 2)
				end
				if ver % 9 == 0 then
					p[19] = row(19)
				end
				if ver == 20 then
					rm = { 1 }
					p[125] = row(1)
				elseif ver == 39 then
					rm = { 125 }
					p[1] = row(1)
				end
				for _, k in rm do
					data[k] = nil
				end
				for k, v in p do
					data[k] = v
				end
			end
			a[ver] = assert(
				Delta.Image(plan, if ver == 1 then data else p, scratch, owner.Img, true, if ver > 1 then rm else nil)
			)
			owner.Img = a[ver]
			b[ver] = assert(Delta.Image(plan, data, scratch))
			check(0, ver)
			check(ver - 1, ver)
			check(math.max(ver - 15, 1), ver)
		end
		for _, v in { 10, 6, 24, 16, 29, 39, 11, 15, 2, 28, 40, 4, 36 } do
			for _, u in { 0, 1, 7, 9, 12, 23, 25, 30, 39, 40 } do
				check(u, v)
			end
		end
	end)
end
