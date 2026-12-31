--!nonstrict
-- A V hook can queue another send or appear while a value is being encoded. The current
-- send must respect the hook and preserve the queued records.

local RS = game:GetService("ReplicatedStorage")
local Jest = require(RS.DevPackages.JestGlobals)
local H = require(script.Parent.Harness)
local Net, t = H.Net, H.Net.T
local it, expect = Jest.it, Jest.expect
local track = H.Tracker()
local Stream = require(RS.Packages.Signet.Sched.Stream)
local action
local function wrap(v)
	local f = action
	action = nil
	if f then
		f()
	end
	return v
end
local w = t.Wrap(t.U8, wrap, function(v)
	return v
end)
local bundle = Net.Define("Controls191b", {
	E = Net.ToClient(w, { Hot = true, Delivery = "Unreliable" }),
	T = Net.ToClient(w, { Hot = true, Delivery = "Unreliable" }),
})
Jest.afterEach(function()
	action = nil
	track.Cleanup()
end)

for _, verdict in { "allow", "veto", "throw", "yield" } do
	it("counts and queues an ordinary V hook's own send on " .. verdict, function()
		local sim = track.Loopback(bundle, { Mode = "Off" })
		local rt = H.Server(sim)
		local ms = H.Internal.Runtime.Member(rt, H.Internal.BundleRecord(bundle).ByPath.E)
		local lease = Stream.Depth()
		sim.Server.E.FireAll(0)
		sim.Step(3)
		local got = {}
		local client = sim.As(sim.Players[1])
		client.E.On(function(v)
			table.insert(got, v)
		end)
		client.T.On(function(v)
			table.insert(got, v)
		end)
		sim.Server.T.FireAll(1)
		local bytes = {}
		local calls = 0
		action = function()
			sim.ServerNet.Use({
				Name = "Hooks191b",
				Outbound = function(ctx)
					calls += 1
					table.insert(bytes, ctx.Bytes)
					if ctx.Event == "Controls191b.E" then
						sim.Server.T.FireAll(2)
						sim.ServerNet.Flush()
						if verdict == "throw" then
							error("hook test", 0)
						elseif verdict == "yield" then
							coroutine.yield()
						end
						return verdict ~= "veto"
					end
					return true
				end,
			})
		end
		local logs = H.Logs()
		sim.Server.E.FireAll(3)
		local vs = rt.Sched.VStream
		local n, head = vs.Count, vs.Head
		sim.Step(3)
		local nlog = #logs.Find("LISTENER_ERROR")
		logs.Stop()
		local sent = if verdict == "veto" then 1 else 2
		expect({
			calls,
			bytes,
			got,
			n,
			head,
			ms.Stats.Sent,
			ms.Stats.BytesOut,
			ms.Stats._ByReason.UseVeto or 0,
			nlog,
			Stream.Depth(),
		}).toEqual({
			2,
			{ 2, 2 },
			if sent == 2 then { 1, 2, 3 } else { 1, 2 },
			sent - 1,
			1,
			sent,
			sent * 2,
			2 - sent,
			if verdict == "throw" or verdict == "yield" then 1 else 0,
			lease,
		})
	end)
end

for _, veto in { false, true } do
	it("splices a side-stream record after a hook that enqueues no V records; veto=" .. tostring(veto), function()
		local sim = track.Loopback(bundle, { Mode = "Off" })
		local rt = H.Server(sim)
		sim.Server.E.FireAll(0)
		sim.Step(3)
		local got = {}
		local client = sim.As(sim.Players[1])
		client.E.On(function(v)
			table.insert(got, v)
		end)
		client.T.On(function(v)
			table.insert(got, v)
		end)
		action = function()
			action = function()
				sim.ServerNet.Use({
					Name = "Side191b",
					Outbound = function(ctx)
						return not veto or ctx.Event ~= "Controls191b.T"
					end,
				})
			end
			sim.Server.T.FireAll(2)
		end
		sim.Server.E.FireAll(3)
		local vs = rt.Sched.VStream
		local before = { vs.Count, vs.Head }
		sim.Step(3)
		expect({ before, got }).toEqual({ { if veto then 1 else 2, 1 }, if veto then { 3 } else { 2, 3 } })
	end)
end

-- Metamethods can run game code without a converter. Try a table in place of a vector
-- or a second numeric argument, then userdata.
local at = { __index = nil :: any, __sub = nil :: any, __add = nil :: any, __mod = nil :: any }
local function act(answer)
	return function()
		wrap(nil)
		return answer
	end
end
at.__index, at.__sub, at.__add, at.__mod = act(1), act(2.5), act(2.5), act(0.5)
local proxy = setmetatable({}, at)
local thing = newproxy(true)
for name, method in at do
	getmetatable(thing)[name] = method
end
local pair = Net.ToClientArgs(function(_a: number, _b: number) end, { Delivery = "Unreliable" })
local values = Net.Define("VHooksValues", {
	Pos = Net.ToClient({ id = t.U8, at = t.Vector3() }, { Delivery = "Unreliable" }),
	Long = Net.ToClient({ id = t.String(80), at = t.Vector3() }, { Delivery = "Unreliable" }),
	Pair = pair(t.U8, t.Raw.F32),
	Turn = pair(t.U8, t.Angle),
	Raw = Net.ToClient(t.Raw.F32, { Delivery = "Unreliable" }),
	Last = Net.ToClient({ id = t.U8, at = t.Vector3() }, { Delivery = "Latest", LatestKey = "id" }),
})
local cases = {
	Pos = { { id = 1, at = Vector3.zero }, { id = 2, at = proxy } },
	Long = { { id = "a", at = Vector3.zero }, { id = "b", at = proxy } },
	Pair = { 1, proxy },
	Turn = { 1, proxy },
	Raw = { 1, thing },
	Last = { { id = 1, at = Vector3.zero }, { id = 2, at = proxy } },
}
for name, case in cases do
	for _, armed in { false, true } do
		it(`{name}: a hook that the value's own code installs has its say on that send; armed: {armed}`, function()
			for _, verdict in { true, false } do
				local sim = track.Loopback(values, { Mode = "Off" })
				local ms = H.Internal.Runtime.Member(H.Server(sim), H.Internal.BundleRecord(values).ByPath[name])
				local got, calls = 0, 0
				sim.As(sim.Players[1])[name].On(function()
					got += 1
				end)
				local fire = sim.Server[name].FireAll
				local two = name == "Pair" or name == "Turn"
				if armed then
					if two then
						fire(1, 1)
					else
						fire(case[1])
					end
					sim.Step(2)
				end
				action = function()
					sim.ServerNet.Use({
						Name = "VHooksValues",
						Outbound = function()
							calls += 1
							return verdict
						end,
					})
				end
				if two then
					fire(1, case[2])
				else
					fire(case[2])
				end
				sim.Step(2)
				local first = if armed then 1 else 0
				local sent = first + if verdict then 1 else 0
				expect({ calls, got, ms.Stats.Sent, ms.Stats._ByReason.UseVeto or 0 }).toEqual({
					1,
					sent,
					sent,
					if verdict then 0 else 1,
				})
			end
		end)
	end
end
