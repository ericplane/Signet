--!nonstrict
-- A subscription can release several queues at once. A cancellation can resume a caller
-- inside a send. Both must preserve the order of pending work.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local Fanout = require(ReplicatedStorage.Packages.Signet.Sched.Fanout)
local it, expect, afterEach = JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net, t = Harness.Net, Harness.Net.T
local track = Harness.Tracker()
local during
local converter = t.Wrap(t.U8, function(v)
	if during then
		during()
	end
	return v
end, function(v)
	return v
end)

local Bundle = Net.Define("SchedulingReview", {
	A = Net.ToClient(t.U8),
	B = Net.ToClient(t.U8),
	Open = Net.ToClient(t.U8),
	Bulk = Net.ToClient(t.U16, { Priority = "Bulk", Broadcast = "Never" }),
	Items = Net.ToClient(t.Array(t.U16, 2000), { Delivery = "Unreliable", Chunk = true }),
	Up = Net.ToServer(converter),
	Read = Net.Call(t.U8, t.U8),
	Convert = Net.Call(converter, t.U8),
	Ask = Net.CallClient(t.U8, t.U8),
})
afterEach(function()
	during = nil
	track.Cleanup()
end)

for _, mode in Harness.Modes do
	local function setup()
		local sim = track.Loopback(Bundle, { Mode = mode })
		local p = sim.Players[1]
		return sim, p, sim.As(p)
	end

	it("keeps consecutive Bulk FireAlls in order in " .. mode, function()
		local sim, _, c = setup()
		local seen = {}
		c.Bulk.On(function(v)
			table.insert(seen, v)
		end)
		sim.Server.Bulk.FireAll(1)
		sim.Server.Bulk.FireAll(2)
		sim.Step(5)
		expect(seen).toEqual({ 1, 2 })
	end)

	it("keeps two first subscriptions in order in " .. mode, function()
		local sim, p, c = setup()
		local seen = {}
		local function record(v)
			table.insert(seen, v)
		end
		c.Open.On(function()
			c.A.On(record)
			c.B.On(record)
		end)
		sim.Server.A.Fire(p, 1)
		sim.Server.B.Fire(p, 2)
		sim.Step(3)
		sim.Server.Open.Fire(p, 0)
		sim.Server.A.Fire(p, 3)
		sim.Step(3)
		expect(seen).toEqual({ 1, 2, 3 })
	end)

	it("merges interleaved queues when subscriptions run in reverse order in " .. mode, function()
		local sim, p, c = setup()
		local seen = {}
		local function record(v)
			table.insert(seen, v)
		end
		c.Open.On(function()
			c.B.On(record)
			c.A.On(record)
		end)
		for n = 1, 6 do
			local face = if n % 2 == 1 then sim.Server.A else sim.Server.B
			face.Fire(p, n)
		end
		sim.Step(3)
		sim.Server.Open.Fire(p, 0)
		sim.Server.B.Fire(p, 7)
		sim.Step(3)
		expect(seen).toEqual({ 1, 2, 3, 4, 5, 6, 7 })
	end)

	it("cancels before waking a caller that immediately flushes in " .. mode, function()
		local sim, p, c = setup()
		local token, seen, result = Net.CancelToken(), 0, nil
		c.Ask.Handle(function(v)
			seen += 1
			return v
		end)
		sim.Spawn(function()
			result = sim.Server.Ask.Try(p, 1, { Cancel = token })
			sim.ServerNet.Flush()
		end)
		token:Cancel()
		sim.Step(5)
		expect(result.Error).toBe("Cancelled")
		expect(seen).toBe(0)
	end)

	it("cancels inside an unrelated encode in " .. mode, function()
		local sim, _, c = setup()
		local token, seen, result = Net.CancelToken(), {}, nil
		sim.Server.Read.Handle(function(_, v)
			table.insert(seen, v)
			return v
		end)
		sim.Server.Up.On(function(_, v)
			table.insert(seen, v)
		end)
		sim.Spawn(function()
			result = c.Read.Try(1, { Cancel = token })
		end)
		during = function()
			token:Cancel()
		end
		c.Up.Fire(2)
		during = nil
		sim.Step(5)
		expect(result.Error).toBe("Cancelled")
		expect(seen).toEqual({ 2 })
	end)

	it("cancels while encoding the request itself in " .. mode, function()
		local sim, _, c = setup()
		local token, seen, result = Net.CancelToken(), 0, nil
		sim.Server.Convert.Handle(function(_, v)
			seen += 1
			return v
		end)
		during = function()
			token:Cancel()
		end
		sim.Spawn(function()
			result = c.Convert.Try(1, { Cancel = token })
		end)
		during = nil
		sim.Step(5)
		expect(seen).toBe(0)
		expect(result.Error).toBe("Cancelled")
	end)

	it("clears every unsent call before waking a shared token's callers in " .. mode, function()
		local sim, p, c = setup()
		local token, seen, errors = Net.CancelToken(), {}, {}
		c.Ask.Handle(function(v)
			table.insert(seen, v)
			return v
		end)
		for i = 1, 2 do
			sim.Spawn(function()
				errors[i] = sim.Server.Ask.Try(p, i, { Cancel = token }).Error
				sim.ServerNet.Flush()
			end)
		end
		token:Cancel()
		sim.Step(5)
		expect(errors).toEqual({ "Cancelled", "Cancelled" })
		expect(seen).toEqual({})
	end)

	for _, how in { "throws", "yields" } do
		it("removes a cancellation when the surrounding encode " .. how .. " in " .. mode, function()
			local sim, _, c = setup()
			local token, seen, result = Net.CancelToken(), {}, nil
			sim.Server.Read.Handle(function(_, v)
				table.insert(seen, v)
				return v
			end)
			sim.Spawn(function()
				result = c.Read.Try(1, { Cancel = token })
			end)
			during = function()
				token:Cancel()
				if how == "throws" then
					error("abort the outer send")
				end
				coroutine.yield()
			end
			local thread = coroutine.create(function()
				pcall(c.Up.Fire, 2)
			end)
			coroutine.resume(thread)
			during = nil
			sim.Step(5)
			if coroutine.status(thread) == "suspended" then
				coroutine.resume(thread)
			end
			expect(result.Error).toBe("Cancelled")
			expect(seen).toEqual({})
		end)
	end

	it("keeps empty arrays on chunked FireList in " .. mode, function()
		local sim, p, c = setup()
		local seen = {}
		c.Items.On(function(v)
			table.insert(seen, #v)
		end)
		sim.Server.Items.FireList({ p }, {})
		sim.Step(3)
		expect(seen).toEqual({ 0 })
	end)
end

it("releases a destroyed group's connection after last Value is removed", function()
	local function define(withValue)
		return Net.Define("SchedulingReload", {
			Gold = if withValue then Net.Value(t.U8, { Default = 1 }) else Net.ToClient(t.U8),
			Keep = Net.ToClient(t.U8),
		})
	end
	local sim = track.Loopback(define(true), { Mode = "Off" })
	local rt = Harness.Server(sim)
	local g = sim.ServerNet.Group("Round1")
	sim.Server.Gold.SetForGroup(g, 9)
	Harness.Internal.Runtime.Register(rt, Harness.Internal.BundleRecord(define(false)))
	g:Destroy()
	expect(rt.Values.GroupConns[g] == nil).toBe(true)
end)

it("releases chunked FireList recipients if array length throws", function()
	local sim = track.Loopback(Bundle, { Mode = "Integrity" })
	local before = Fanout.TargetDepth()
	local broken = setmetatable({ 1 }, {
		__len = function()
			error("length failed")
		end,
	})
	local ok = pcall(sim.Server.Items.FireList, { sim.Players[1] }, broken)
	local after = Fanout.TargetDepth()
	Fanout.ReleaseOwned(coroutine.running())
	expect(ok).toBe(false)
	expect(after).toBe(before)
end)
