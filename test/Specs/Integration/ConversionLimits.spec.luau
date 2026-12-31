--!nonstrict
-- A second Welcome can change the generic limit. A refused or yielding conversion must
-- still leave the next reply or Latest send intact.

local RS = game:GetService("ReplicatedStorage")
local Jest = require(RS.DevPackages.JestGlobals)
local H = require(script.Parent.Harness)
local SessionServer = require(RS.Packages.Signet.Session.Server)
local Host = require(script.Parent.Parent.Parent.Helpers.TestHost)
local Net, t = H.Net, H.Net.T
local it, expect = Jest.it, Jest.expect
local itLune = if Host.IsLune then it else it.skip
local track = H.Tracker()
Jest.afterEach(track.Cleanup)
local bundle = Net.Define("ReviewControls196", {
	Blob = Net.ToClient(t.Unknown(30000)),
	Small = Net.Call(t.U8, t.U8),
	Medium = Net.Call(t.U8, t.U16),
	Real = Net.Call(t.U8, t.F32),
	Trio = Net.Call(t.U8, t.Struct({ a = t.U16, m = t.Raw.F32, z = t.U16 })),
})

it("takes the new generic ceiling from a second and third Welcome", function()
	local sim = track.Loopback(bundle, { Mode = "Off", Config = { Server = { Limits = { MaxRelFrame = 1024 } } } })
	local player = sim.Players[1]
	local server, client = H.Server(sim), H.Client(sim, player)
	local got = {}
	sim.As(player).Blob.On(function(v)
		table.insert(got, { string.sub(v, 1, 1), #v })
	end)
	local function nextWelcome(limit)
		local cfg = table.clone(server.Config)
		cfg.Server = table.clone(cfg.Server)
		cfg.Server.Limits = table.clone(cfg.Server.Limits)
		cfg.Server.Limits.MaxRelFrame = limit
		server.Config = cfg
		SessionServer.Rehello(server, H.Session(sim, player), 2)
		H.StepUntil(sim, function()
			return client.Client.Limits.MaxRelFrame == limit and H.Ready(sim, player)
		end, 600, "both peers ready after renegotiation")
	end
	sim.Step(3)
	sim.Server.Blob.FireAll(string.rep("a", 12000))
	sim.Step(3)
	nextWelcome(2048)
	sim.Server.Blob.FireAll(string.rep("b", 20000))
	sim.Step(3)
	nextWelcome(1024)
	local stream = require(RS.Packages.Signet.Sched.Stream)
	local previous = stream.FrameCeiling
	stream.FrameCeiling = function(rt)
		return if rt.Realm == "Server" then 1e6 else previous(rt)
	end
	local ok, problem = pcall(function()
		sim.Server.Blob.FireAll(string.rep("c", 20000))
		sim.Step(3)
	end)
	stream.FrameCeiling = previous
	if not ok then
		error(problem, 0)
	end
	sim.Server.Blob.FireAll(string.rep("d", 12000))
	sim.Step(3)
	expect(got).toEqual({ { "a", 12000 }, { "b", 20000 }, { "d", 12000 } })
end)

for _, key in { "Small", "Medium", "Real" } do
	it("returns the same refusal and leaves the next numeric reply whole for " .. key, function()
		local sim = track.Loopback(bundle, { Mode = "Off" })
		local player = sim.Players[1]
		sim.Server[key].Handle(function(_, v)
			return if v == 1 then "bad" elseif v == 2 then 0 / 0 else 17
		end)
		local function call(v)
			return sim.Await(function()
				return sim.As(player)[key].Try(v)
			end)
		end
		local wrong, nan, good = call(1), call(2), call(3)
		expect(wrong).toEqual({ Ok = false, Error = "HandlerError" })
		expect(nan).toEqual(wrong)
		expect(good).toEqual({ Ok = true, Value = 17 })
		expect(H.PlayerState(sim, player).RpcInFlight).toBe(0)
	end)
end

it("settles a reply whose __index attempts to yield and a later reply", function()
	local sim = track.Loopback(bundle)
	local player = sim.Players[1]
	local parked, results = nil, {}
	sim.Server.Trio.Handle(function(_, v)
		if v == 1 then
			return setmetatable({ a = 11, z = 13 }, {
				__index = function(_, k)
					if k == "m" then
						parked = coroutine.running()
						coroutine.yield()
						return 12
					end
					return nil
				end,
			})
		end
		return { a = 21, m = 22, z = 23 }
	end)
	local function call(v)
		sim.Spawn(function()
			results[v] = sim.As(player).Trio.Try(v)
		end)
		sim.Step(3)
	end
	call(1)
	expect(parked ~= nil).toBe(true)
	call(2)
	if results[1] == nil and coroutine.status(parked) == "suspended" then
		coroutine.resume(parked)
	end
	sim.Step(3)
	expect(results[2]).toEqual({ Ok = true, Value = { a = 21, m = 22, z = 23 } })
	expect(results[1]).toEqual({ Ok = false, Error = "HandlerError" })
	expect(H.PlayerState(sim, player).RpcInFlight).toBe(0)
end)

itLune("counts the startup slices for a U8-only server when every checkpoint hits the budget", function()
	local fresh = Host.Raw.NewRequireScope()
	local net = fresh(RS.Packages.Signet)
	local runtime, mockNet = net._Internal.Runtime, H.MockNet
	local mock = mockNet.New({ Seed = 1, FakePlayers = net._Internal.FakePlayers })
	local seams = mockNet.ServerSeams(mock)
	local cpu, waits = 0, 0
	seams.Clock.Cpu = function()
		cpu += 0.1
		return cpu
	end
	local wait = seams.Scheduler.Wait
	seams.Scheduler.Wait = function(...)
		waits += 1
		return wait(...)
	end
	local rt = runtime.New({
		Realm = "Server",
		Name = "ReviewPreload196",
		Default = false,
		Config = { Profile = { Mode = "Off" } },
		Transport = seams.Transport,
		Clock = seams.Clock,
		Scheduler = seams.Scheduler,
		Entropy = seams.Entropy,
		Host = seams.Host,
	})
	local def = net.Define("ReviewPreload196", { E = net.ToClient(net.T.U8) })
	runtime.Register(rt, net._Internal.BundleRecord(def))
	local done = false
	mockNet.Spawn(mock, function()
		runtime.Preload(rt, function()
			return rt.State == "Created"
		end)
		done = true
	end)
	for _ = 1, 900 do
		if done then
			break
		end
		mockNet.Step(mock)
	end
	runtime.Stop(rt)
	mockNet.Destroy(mock)
	expect(done).toBe(true)
	expect(waits).toBe(31)
end)

for _, variant in { "throw", "yield" } do
	it("keeps the emitted prefix and accepts a later Latest send after a " .. variant .. " in a converter", function()
		local parked, armed = nil, true
		local item = t.Struct({
			id = t.U8,
			n = t.Wrap(t.U8, function(v)
				if v == 99 and armed then
					if variant == "throw" then
						error("review converter", 0)
					end
					armed = false
					parked = coroutine.running()
					coroutine.yield()
				end
				return v
			end, function(v)
				return v
			end),
		})
		local def = Net.Define(
			"ReviewLatest196" .. variant,
			{ E = Net.ToClient(item, { Delivery = "Latest", LatestKey = "id", OnInvalid = "Error" }) }
		)
		local sim = track.Loopback(def, { Mode = "Off" })
		local player, got = sim.Players[1], {}
		sim.As(player).E.On(function(v)
			table.insert(got, { v.id, v.n })
		end)
		sim.Step(3)
		local completed, success = false, nil
		sim.Spawn(function()
			success = pcall(sim.Server.E.FireAllEach, { { id = 1, n = 1 }, { id = 2, n = 99 }, { id = 3, n = 3 } })
			completed = true
		end)
		sim.Step(3)
		if parked and coroutine.status(parked) == "suspended" then
			coroutine.resume(parked)
		end
		sim.Step(3)
		sim.Server.E.FireAllEach({ { id = 1, n = 4 }, { id = 2, n = 5 } })
		sim.Step(3)
		expect(completed).toBe(true)
		expect({ success, got }).toEqual({ false, { { 1, 1 }, { 1, 4 }, { 2, 5 } } })
	end)
end
