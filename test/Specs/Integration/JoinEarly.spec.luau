--!nonstrict
-- Client preload needs only the modules used before or during the handshake.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local TestHost = require(script.Parent.Parent.Parent.Helpers.TestHost)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local itLune = if TestHost.IsLune then JestGlobals.it else JestGlobals.it.skip
local Net = Harness.Net
local MockNet = Harness.MockNet
local Signet = ReplicatedStorage.Packages.Signet
local Codec = Signet.Codec

local ROSTER = function(t)
	return t.Array(t.Struct({ name = t.String(16), hp = t.U8 }), 8)
end
local SHAPES = {
	-- Without a value nothing arrives at Ready. The first use below is each
	-- module's first use.
	Uses = function(net)
		local t = net.T
		return {
			-- selene: allow(unused_variable) -- the signature names the tuple arguments; its body never runs
			Pair = net.ToServerArgs(function(code: number, x: number) end, { Hot = true })(t.U8, t.F32),
			Ask = net.Call(t.U8, t.U16),
			Roster = net.ToClient(ROSTER(t)),
			Ping = net.ToClient(t.U8),
		}
	end,
	Delta = function(net)
		local t = net.T
		return {
			State = net.Value(t.Map(t.U16, t.Struct({ count = t.U16, level = t.U8 }), 64), { Delta = true }),
			Ping = net.ToServer(t.U8),
			Down = net.ToClient(t.U8),
		}
	end,
}
local function define(net, shape: string)
	return net.Define(`JoinEarly{shape}`, SHAPES[shape](net), { Audience = "Everyone" })
end
local Bundles = {}
for shape in SHAPES do
	Bundles[shape] = define(Net, shape)
end

local track = Harness.Tracker()
local owned = {}
afterEach(function()
	for _, entry in owned do
		if entry.Self.State ~= "Stopped" then
			pcall(entry.Runtime.Stop, entry.Self)
		end
		if entry.Mock ~= nil then
			MockNet.Destroy(entry.Mock)
		end
	end
	table.clear(owned)
	track.Cleanup()
end)

local function seamsOptions(realm: string, name: string, seams, config)
	return {
		Realm = realm,
		Name = name,
		Default = false,
		Config = config,
		Transport = seams.Transport,
		Clock = seams.Clock,
		Scheduler = seams.Scheduler,
		Entropy = seams.Entropy,
		Host = seams.Host,
	}
end

-- Start each client in a fresh require scope. Adjust its CPU clock to model a faster or
-- slower device.
local function clientFresh(shape: string, scale: { number }?)
	local requireFresh, loaded = TestHost.Raw.NewRequireScope()
	local net = requireFresh(Signet)
	local sim = track.Loopback(Bundles[shape], { Mode = "Integrity", Manual = true, Players = 0 })
	local server = Harness.Server(sim)
	Harness.StepUntil(sim, function()
		return server.ServerHandshake.Public ~= nil
	end, 120, "static key")
	local mock = sim._MockNet
	local Internal = net._Internal
	local Runtime = Internal.Runtime
	local record = Internal.BundleRecord(define(net, shape))
	local afterDefine = loaded(Codec.Arity)
	local player = MockNet.AddPlayer(mock, { LoadDelay = 0 })
	local seams = MockNet.ClientSeams(mock, player)
	local rate = scale or { 0.1 }
	local last, virtual = os.clock(), os.clock()
	seams.Clock.Cpu = function()
		local now = os.clock()
		virtual += (now - last) * rate[1]
		last = now
		return virtual
	end
	local rt = Runtime.New(seamsOptions("Client", "JoinEarly", seams))
	rt.Studio = false
	Runtime.Register(rt, record)
	table.insert(owned, { Runtime = Runtime, Self = rt })
	local join = {
		Sim = sim,
		Server = server,
		Player = player,
		Runtime = rt,
		Loaded = loaded,
		Mock = mock,
		Module = Runtime,
		ArityAtDefine = afterDefine,
		Faces = Internal.Faces.Build(rt, record, "Client"),
	}
	MockNet.Spawn(mock, function()
		Runtime.Preload(rt, function()
			return rt.State == "Created"
		end)
		join.AtStart = { Arity = loaded(Codec.Arity), Items = loaded(Codec.Items) }
		Runtime.Start(rt)
	end)
	-- Check the client's module cache at Ready and again after its deferred work runs.
	local function codecs(): { [string]: boolean }
		local out = {}
		for _, name in { "Flat", "Arity", "Items", "Delta", "DeltaApply" } do
			out[name] = loaded(Codec[name])
		end
		return out
	end
	join.Codecs = codecs
	Harness.StepUntil(sim, function()
		if Runtime.IsReady(rt, nil) then
			return true
		end
		join.BeforeReady = codecs()
		return false
	end, 900, "Ready")
	return join
end

-- Give the server its own require scope and MockNet with the chosen mode and shape.
local function serverFresh(shape: string, mode: string)
	local requireFresh, loaded = TestHost.Raw.NewRequireScope()
	local net = requireFresh(Signet)
	local Internal = net._Internal
	local Runtime = Internal.Runtime
	local mock =
		MockNet.New({ Seed = 3, FakePlayers = Internal.FakePlayers, Blake3 = Internal.Platform.Roblox.Blake3() })
	local rt = Runtime.New(seamsOptions("Server", "JoinEarlyServer", MockNet.ServerSeams(mock), {
		Profile = { Mode = mode },
	}))
	rt.Studio = false
	local record = Internal.BundleRecord(define(net, shape))
	Runtime.Register(rt, record)
	table.insert(owned, { Runtime = Runtime, Self = rt, Mock = mock })
	return {
		Net = net,
		Runtime = Runtime,
		Self = rt,
		Mock = mock,
		Loaded = loaded,
		Faces = Internal.Faces.Build(rt, record, "Server"),
	}
end

local function stepUntil(mock, predicate: () -> boolean, frames: number, what: string)
	for _ = 1, frames do
		if predicate() then
			return
		end
		MockNet.Step(mock)
		local errors = MockNet.TakeErrors(mock)
		if errors[1] ~= nil then
			error(errors[1], 0)
		end
	end
	error(`JoinEarly: no {what} within {frames} frames`, 0)
end

-- Start a shared-scope client as Loopback does and run it to Ready on the fresh
-- server's MockNet.
local function joinShared(s, shape: string)
	local Runtime = Net._Internal.Runtime
	local player = MockNet.AddPlayer(s.Mock, { LoadDelay = 0 })
	local seams = MockNet.ClientSeams(s.Mock, player)
	local rt = Runtime.New(seamsOptions("Client", "JoinEarlyShared", seams))
	rt.Studio = false
	local record = Net._Internal.BundleRecord(Bundles[shape])
	Runtime.Register(rt, record)
	table.insert(owned, { Runtime = Runtime, Self = rt })
	local faces = Net._Internal.Faces.Build(rt, record, "Client")
	Runtime.Start(rt)
	stepUntil(s.Mock, function()
		return Runtime.IsReady(rt, nil) and s.Runtime.IsReady(s.Self, player)
	end, 900, "Ready")
	return { Player = player, Runtime = rt, Faces = faces }
end

describe("join early start", function()
	itLune("a client's Preload leaves Codec/Arity to its first use after Ready; the late work loads it", function()
		local join = clientFresh("Uses")
		-- Net.Define compiles no codec.
		expect(join.ArityAtDefine).toBe(false)
		expect(join.AtStart).toEqual({ Arity = false, Items = false })
		-- Reaching Ready alone loads no further codec.
		expect(join.Loaded(Codec.Arity)).toBe(false)
		for _ = 1, 10 do
			MockNet.Step(join.Mock)
		end
		expect(join.Loaded(Codec.Arity)).toBe(true)
		expect(join.Loaded(Codec.Items)).toBe(true)
	end)

	itLune("a tuple Fire (Hot) in the frame after Ready loads Codec/Arity at once and arrives", function()
		local join = clientFresh("Uses")
		local got = {}
		join.Sim.Server.Pair.On(function(_player, code, x)
			table.insert(got, { code, x })
		end)
		expect(join.Loaded(Codec.Arity)).toBe(false)
		join.Faces.Pair.Fire(7, 0.5)
		expect(join.Loaded(Codec.Arity)).toBe(true)
		Harness.StepUntil(join.Sim, function()
			return got[1] ~= nil
		end, 120, "the tuple")
		expect(got[1]).toEqual({ 7, 0.5 })
		expect(#join.Sim.Violations(join.Player)).toBe(0)
	end)

	itLune("an Invoke in the frame after Ready loads its codecs at once and gets its answer", function()
		local join = clientFresh("Uses")
		join.Sim.Server.Ask.Handle(function(_player, n)
			return n * 3
		end)
		expect(join.Loaded(Codec.Arity)).toBe(false)
		local answer = join.Sim.Await(function()
			return join.Faces.Ask.Invoke(11)
		end, 120)
		expect(answer).toBe(33)
	end)

	itLune("a struct array that arrives in the frame after Ready loads Codec/Items at its first decode", function()
		local join = clientFresh("Uses")
		local got = {}
		join.Faces.Roster.On(function(roster)
			table.insert(got, roster)
		end)
		expect(join.Loaded(Codec.Items)).toBe(false)
		join.Sim.Server.Roster.Fire(join.Player, { { name = "a", hp = 3 }, { name = "bb", hp = 200 } })
		Harness.StepUntil(join.Sim, function()
			return got[1] ~= nil
		end, 120, "the roster")
		expect(got[1]).toEqual({ { name = "a", hp = 3 }, { name = "bb", hp = 200 } })
		expect(join.Loaded(Codec.Items)).toBe(true)
	end)

	itLune("a delta value's keyframe loads its four codec modules in the Ready frame", function()
		local join = clientFresh("Delta")
		local none = { Flat = false, Arity = false, Items = false, Delta = false, DeltaApply = false }
		expect(join.BeforeReady).toEqual(none)
		expect(join.Codecs()).toEqual({ Flat = true, Arity = true, Items = false, Delta = true, DeltaApply = true })
	end)

	itLune("after Ready the late work loads at most one module per Heartbeat, none in the Ready frame", function()
		local rate = { 0.1 }
		local join = clientFresh("Uses", rate)
		-- At this rate each module required by deferred work takes longer
		-- than its 2 ms slice.
		rate[1] = 1000
		local watched = { Codec.Arity, Codec.Flat, Codec.Items }
		local function count(): number
			local n = 0
			for _, module in watched do
				n += if join.Loaded(module) then 1 else 0
			end
			return n
		end
		expect(count()).toBe(0)
		local perFrame = {}
		local before = 0
		for _ = 1, 40 do
			MockNet.Step(join.Mock)
			local now = count()
			table.insert(perFrame, now - before)
			before = now
		end
		for i, n in perFrame do
			expect(`{i}: {n <= 1}`).toBe(`{i}: true`)
		end
		expect(before).toBe(#watched)
	end)

	itLune("a client stopped before its late work ends leaves it without an error", function()
		local rate = { 0.1 }
		local join = clientFresh("Uses", rate)
		rate[1] = 1000
		MockNet.Step(join.Mock)
		MockNet.Step(join.Mock)
		join.Module.Stop(join.Runtime)
		for _ = 1, 8 do
			MockNet.Step(join.Mock)
		end
		expect(MockNet.TakeErrors(join.Mock)).toEqual({})
		expect(join.Loaded(Codec.Items)).toBe(false)
	end)

	itLune("on a cold engine a client's Preload checkpoints under the 6 ms join budget, loaded or not", function()
		-- Advance CPU time on reads so preload yields predictably on either host.
		local function waitsOf(realm: string, loaded: boolean?): number
			local requireFresh = TestHost.Raw.NewRequireScope()
			local net = requireFresh(Signet)
			local Internal = net._Internal
			local mock = MockNet.New({ Seed = 5, FakePlayers = Internal.FakePlayers })
			local player = MockNet.AddPlayer(mock, {})
			local seams = if realm == "Server" then MockNet.ServerSeams(mock) else MockNet.ClientSeams(mock, player)
			local config = if realm == "Server" then { Profile = { Mode = "Off" } } else nil
			local rt = Internal.Runtime.New(seamsOptions(realm, "Slices", seams, config))
			table.insert(owned, { Runtime = Internal.Runtime, Self = rt, Mock = mock })
			rt.EditMode = realm == "Client"
			if loaded ~= nil then
				rt.Host.IsLoaded = function()
					return loaded
				end
			end
			local ticks, waits = 0, 0
			rt.Clock.Cpu = function()
				ticks += 0.001
				return ticks
			end
			rt.Scheduler.Wait = function()
				waits += 1
			end
			Internal.Runtime.Preload(rt, function()
				return true
			end)
			return waits
		end
		local server = waitsOf("Server")
		local client = waitsOf("Client", false)
		expect(client > 1).toBe(true)
		expect(client * 2 < server).toBe(true)
		expect(waitsOf("Client", true)).toBe(client)
		expect(waitsOf("Client", nil)).toBe(client)
	end)

	for _, mode in { "Integrity", "Off" } do
		itLune(
			`a server never requires Session/Client: Preload, Start, a join and traffic each way ({mode})`,
			function()
				local s = serverFresh("Uses", mode)
				local done = false
				MockNet.Spawn(s.Mock, function()
					s.Runtime.Preload(s.Self, function()
						return s.Self.State == "Created"
					end)
					s.Runtime.Start(s.Self)
					done = true
				end)
				stepUntil(s.Mock, function()
					return done
				end, 900, "server start")
				local client = joinShared(s, "Uses")
				local up, down = {}, {}
				s.Faces.Pair.On(function(_player, code, x)
					table.insert(up, { code, x })
				end)
				client.Faces.Ping.On(function(v)
					table.insert(down, v)
				end)
				client.Faces.Pair.Fire(2, 0.25)
				s.Faces.Ping.Fire(client.Player, 9)
				stepUntil(s.Mock, function()
					return up[1] ~= nil and down[1] ~= nil
				end, 120, "traffic")
				expect(up[1]).toEqual({ 2, 0.25 })
				expect(down[1]).toBe(9)
				s.Runtime.Stop(s.Self)
				expect(s.Loaded(Signet.Session.Server)).toBe(true)
				expect(s.Loaded(Signet.Session.Client)).toBe(false)
			end
		)
	end

	itLune("a server's Net.Define of a delta value loads no Codec/Delta; its Preload builds the line", function()
		local s = serverFresh("Delta", "Integrity")
		expect(s.Loaded(Codec.DeltaPlan)).toBe(true)
		expect(s.Loaded(Codec.Delta)).toBe(false)
		local done = false
		MockNet.Spawn(s.Mock, function()
			s.Runtime.Preload(s.Self, function()
				return s.Self.State == "Created"
			end)
			done = true
		end)
		stepUntil(s.Mock, function()
			return done
		end, 900, "server Preload")
		expect(s.Loaded(Codec.Delta)).toBe(true)
	end)

	itLune("a server's first Set before any Preload builds the default line at once; joins get each version", function()
		local s = serverFresh("Delta", "Integrity")
		expect(s.Loaded(Codec.Delta)).toBe(false)
		s.Faces.State.Set({ [3] = { count = 1, level = 2 } })
		expect(s.Loaded(Codec.Delta)).toBe(true)
		s.Runtime.Start(s.Self)
		local client = joinShared(s, "Delta")
		local got = {}
		client.Faces.State.Observe(function(value)
			table.insert(got, value)
		end)
		stepUntil(s.Mock, function()
			local last = got[#got]
			return last ~= nil and last[3] ~= nil and last[3].count == 1
		end, 120, "the value")
		s.Faces.State.Set({ [3] = { count = 4, level = 2 }, [8] = { count = 1, level = 1 } })
		stepUntil(s.Mock, function()
			local last = got[#got]
			return last ~= nil and last[8] ~= nil and last[3].count == 4
		end, 120, "a delta record")
	end)

	itLune("a server whose delta value is never Set sends the default from the line its first record builds", function()
		local s = serverFresh("Delta", "Off")
		s.Runtime.Start(s.Self)
		expect(s.Loaded(Codec.Delta)).toBe(false)
		local client = joinShared(s, "Delta")
		local got = {}
		client.Faces.State.Observe(function(value)
			table.insert(got, value)
		end)
		stepUntil(s.Mock, function()
			return got[1] ~= nil
		end, 120, "the default")
		expect(got[#got]).toEqual({})
		expect(s.Loaded(Codec.Delta)).toBe(true)
	end)

	it("a hot reload that changes only a delta value's Default keeps the server and a joiner agreeing", function()
		-- The member hash excludes Default, so reload keeps the value. A line built
		-- later must use that value for its image.
		local S = Net.T.Struct({ a = Net.T.U8, b = Net.T.U16 })
		local function hot(default)
			return Net.Define("JoinEarlyHotDefault", { V = Net.Value(S, { Delta = true, Default = default }) })
		end
		local sim = track.Loopback(hot({ a = 1, b = 1 }), { Mode = "Integrity", Players = 0, Manual = true })
		sim.Step(1)
		local Runtime = Harness.Internal.Runtime
		local newer = Harness.Internal.BundleRecord(hot({ a = 2, b = 222 }))
		local server = Harness.Server(sim)
		Runtime.Register(server, newer)
		local held = Harness.Internal.Faces.Build(server, newer, "Server").V.Get()
		expect(held).toEqual({ a = 1, b = 1 })
		local bob = sim.AddPlayer({ LoadDelay = 0.1 })
		local client = Harness.Client(sim, bob)
		Runtime.Register(client, newer)
		Harness.StepUntil(sim, function()
			return Harness.Ready(sim, bob)
		end, 600, "bob's handshake")
		sim.Step(3)
		expect(Harness.Internal.Faces.Build(client, newer, "Client").V.Get()).toEqual(held)
	end)
end)
