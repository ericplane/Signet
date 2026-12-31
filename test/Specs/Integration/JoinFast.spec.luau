--!nonstrict
-- Define registration and client startup load only the codecs needed at each stage.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local TestHost = require(script.Parent.Parent.Parent.Helpers.TestHost)

local describe, expect, afterEach = JestGlobals.describe, JestGlobals.expect, JestGlobals.afterEach
local itLune = if TestHost.IsLune then JestGlobals.it else JestGlobals.it.skip
local Net = Harness.Net
local MockNet = Harness.MockNet
local Signet = ReplicatedStorage.Packages.Signet
local Codec = Signet.Codec

-- Variable-width fields exclude a struct array from the columnar path.
local ROSTER = function(t)
	return t.Array(t.Struct({ name = t.String(16), hp = t.U8 }), 8)
end
local SHAPES = {
	Delta = function(net)
		local t = net.T
		return {
			State = net.Value(t.Map(t.U16, t.Struct({ count = t.U16, level = t.U8 }), 64), { Delta = true }),
			Ping = net.ToServer(t.U8),
		}
	end,
	Items = function(net)
		local t = net.T
		return {
			Roster = net.ToClient(t.Array(t.Struct({ name = t.String(16), hp = t.U8 }), 8)),
			Ping = net.ToServer(t.U8),
		}
	end,
	Columnar = function(net)
		local t = net.T
		return {
			Points = net.ToClient(t.Array(t.Struct({ x = t.F32, y = t.F32 }), 8)),
			Bytes = net.ToClient(t.Array(t.U8, 8)),
			Ping = net.ToServer(t.U8),
		}
	end,
	CallItems = function(net)
		local t = net.T
		return {
			Ask = net.Call(t.U8, ROSTER(t)),
			Ping = net.ToServer(t.U8),
		}
	end,
	TupleItems = function(net)
		local t = net.T
		return {
			-- selene: allow(unused_variable) -- the signature names the tuple arguments; its body never runs
			Team = net.ToClientArgs(function(code: number, roster: { any }) end)(t.U8, ROSTER(t)),
			Ping = net.ToServer(t.U8),
		}
	end,
	OptionalItems = function(net)
		local t = net.T
		return {
			Slots = net.ToClient(t.Array(t.Optional(t.Struct({ name = t.String(16), hp = t.U8 })), 8)),
			Ping = net.ToServer(t.U8),
		}
	end,
	-- Nest the array inside a struct so memberModules must walk past the top of the
	-- schema to find it.
	NestedItems = function(net)
		local t = net.T
		return {
			Squad = net.ToClient(t.Struct({ tag = t.U8, team = ROSTER(t) })),
			Ping = net.ToServer(t.U8),
		}
	end,
}

local function define(net, shape: string)
	return net.Define(`JoinFast{shape}`, SHAPES[shape](net), { Audience = "Everyone" })
end
local Bundles = {}
for shape in SHAPES do
	Bundles[shape] = define(Net, shape)
end

local track = Harness.Tracker()
local clients = {}
afterEach(function()
	for _, client in clients do
		if client.Self.State ~= "Stopped" then
			pcall(client.Runtime.Stop, client.Self)
		end
		if client.Mock ~= nil then
			MockNet.Destroy(client.Mock)
		end
	end
	table.clear(clients)
	track.Cleanup()
end)

-- A fresh require scope isolates the client's module loads. Loopback can also start the
-- client without preload.
local function joinFresh(shape: string, noPreload: boolean?)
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
	local beforeDefine = { Delta = loaded(Codec.Delta), DeltaPlan = loaded(Codec.DeltaPlan) }
	local record = Internal.BundleRecord(define(net, shape))
	local player = MockNet.AddPlayer(mock, { LoadDelay = 0 })
	local seams = MockNet.ClientSeams(mock, player)

	local rt = Runtime.New({
		Realm = "Client",
		Name = "JoinFast",
		Default = false,
		Transport = seams.Transport,
		Clock = seams.Clock,
		Scheduler = seams.Scheduler,
		Entropy = seams.Entropy,
		Host = seams.Host,
	})
	rt.Studio = false
	local atDefine = {
		Delta = loaded(Codec.Delta),
		DeltaPlan = loaded(Codec.DeltaPlan),
		DeltaApply = loaded(Codec.DeltaApply),
		Items = loaded(Codec.Items),
	}
	Runtime.Register(rt, record)
	table.insert(clients, { Runtime = Runtime, Self = rt })
	local join = {
		Sim = sim,
		Player = player,
		Runtime = rt,
		Loaded = loaded,
		BeforeDefine = beforeDefine,
		AtDefine = atDefine,
		Faces = Internal.Faces.Build(rt, record, "Client"),
	}
	MockNet.Spawn(mock, function()
		if not noPreload then
			Runtime.Preload(rt, function()
				return rt.State == "Created"
			end)
		end
		join.AtStart = {
			Delta = loaded(Codec.Delta),
			DeltaApply = loaded(Codec.DeltaApply),
			Items = loaded(Codec.Items),
		}
		Runtime.Start(rt)
	end)
	Harness.StepUntil(sim, function()
		return Runtime.IsReady(rt, nil) and Runtime.IsReady(server, player)
	end, 900, "Ready")
	local function now()
		return { Delta = loaded(Codec.Delta), DeltaApply = loaded(Codec.DeltaApply), Items = loaded(Codec.Items) }
	end
	join.AtReady = now()
	for _ = 1, 10 do
		MockNet.Step(mock)
	end
	join.Late = now()
	return join
end

-- Use a fresh server scope to inspect the modules loaded by preload.
local function preloadServerFresh(shape: string)
	local requireFresh, loaded = TestHost.Raw.NewRequireScope()
	local net = requireFresh(Signet)
	local Internal = net._Internal
	local Runtime = Internal.Runtime
	local mock =
		MockNet.New({ Seed = 1, FakePlayers = Internal.FakePlayers, Blake3 = Internal.Platform.Roblox.Blake3() })
	local seams = MockNet.ServerSeams(mock)
	local rt = Runtime.New({
		Realm = "Server",
		Name = "JoinFastServer",
		Default = false,
		Transport = seams.Transport,
		Clock = seams.Clock,
		Scheduler = seams.Scheduler,
		Entropy = seams.Entropy,
		Host = seams.Host,
	})
	Runtime.Register(rt, Internal.BundleRecord(define(net, shape)))
	table.insert(clients, { Runtime = Runtime, Self = rt, Mock = mock })
	local done = false
	MockNet.Spawn(mock, function()
		Runtime.Preload(rt, function()
			return rt.State == "Created"
		end)
		done = true
	end)
	for _ = 1, 900 do
		if done then
			break
		end
		MockNet.Step(mock)
	end
	expect(done).toBe(true)
	return { Delta = loaded(Codec.Delta), DeltaApply = loaded(Codec.DeltaApply), Items = loaded(Codec.Items) }
end

describe("codec modules a member reaches load before their first use", function()
	itLune("Net.Define of a delta value loads Codec/DeltaPlan, not the native Codec/Delta", function()
		local join = joinFresh("Delta")
		expect(join.BeforeDefine).toEqual({ Delta = false, DeltaPlan = false })
		expect(join.AtDefine).toEqual({ Delta = false, DeltaPlan = true, DeltaApply = false, Items = false })
	end)

	itLune(
		"a client loads Codec/Delta and Codec/DeltaApply for a delta value after its first Ready; records load nothing",
		function()
			local join = joinFresh("Delta")
			expect(join.AtStart).toEqual({ Delta = false, DeltaApply = false, Items = false })
			expect(join.AtReady).toEqual({ Delta = true, DeltaApply = true, Items = false })
			expect(join.Late).toEqual({ Delta = true, DeltaApply = true, Items = false })
			local got = {}
			join.Faces.State.Observe(function(value)
				table.insert(got, value)
			end)
			join.Sim.Server.State.Set({ [7] = { count = 3, level = 2 } })
			Harness.StepUntil(join.Sim, function()
				local last = got[#got]
				return last ~= nil and last[7] ~= nil and last[7].count == 3
			end, 120, "the delta value")
			join.Sim.Server.State.Set({ [7] = { count = 4, level = 2 }, [9] = { count = 1, level = 1 } })
			Harness.StepUntil(join.Sim, function()
				local last = got[#got]
				return last ~= nil and last[9] ~= nil and last[7].count == 4
			end, 120, "a delta record")
			expect(#join.Sim.Violations(join.Player)).toBe(0)
		end
	)

	itLune("a client loads Codec/Items for an array of structs without a columnar layout after Ready", function()
		local join = joinFresh("Items")
		expect(join.AtStart).toEqual({ Delta = false, DeltaApply = false, Items = false })
		expect(join.Late).toEqual({ Delta = false, DeltaApply = false, Items = true })
		expect(join.AtDefine.DeltaPlan).toBe(false)
		local got = {}
		join.Faces.Roster.On(function(roster)
			table.insert(got, roster)
		end)
		join.Sim.Server.Roster.Fire(join.Player, { { name = "a", hp = 3 }, { name = "bb", hp = 200 } })
		Harness.StepUntil(join.Sim, function()
			return got[1] ~= nil
		end, 120, "the roster")
		expect(got[1]).toEqual({ { name = "a", hp = 3 }, { name = "bb", hp = 200 } })
	end)

	itLune("without Preload, that array's first decode loads Codec/Items: the first-use hitch Preload takes", function()
		local join = joinFresh("Items", true)
		expect(join.AtStart.Items).toBe(false)
		expect(join.Late.Items).toBe(false)
		local got = {}
		join.Faces.Roster.On(function(roster)
			table.insert(got, roster)
		end)
		expect(join.Loaded(Codec.Items)).toBe(false)
		join.Sim.Server.Roster.Fire(join.Player, { { name = "c", hp = 1 } })
		Harness.StepUntil(join.Sim, function()
			return got[1] ~= nil
		end, 120, "the roster")
		expect(join.Loaded(Codec.Items)).toBe(true)
	end)

	itLune("columnar and scalar arrays never reach Codec/Items: neither Preload nor their traffic loads it", function()
		local join = joinFresh("Columnar")
		expect(join.Late).toEqual({ Delta = false, DeltaApply = false, Items = false })
		local points, bytes = {}, {}
		join.Faces.Points.On(function(v)
			table.insert(points, v)
		end)
		join.Faces.Bytes.On(function(v)
			table.insert(bytes, v)
		end)
		join.Sim.Server.Points.Fire(join.Player, { { x = 1, y = 2 }, { x = 3, y = 4 } })
		join.Sim.Server.Bytes.Fire(join.Player, { 1, 2, 3 })
		Harness.StepUntil(join.Sim, function()
			return points[1] ~= nil and bytes[1] ~= nil
		end, 120, "both arrays")
		expect(points[1]).toEqual({ { x = 1, y = 2 }, { x = 3, y = 4 } })
		expect(join.Loaded(Codec.Items)).toBe(false)
	end)

	itLune(
		"a server's Preload loads Codec/Delta for a delta value, never Codec/DeltaApply (a client's alone)",
		function()
			expect(preloadServerFresh("Delta")).toEqual({ Delta = true, DeltaApply = false, Items = false })
		end
	)

	itLune("a call whose response is such an array: the client loads Codec/Items after Ready", function()
		local join = joinFresh("CallItems")
		expect(join.AtStart.Items).toBe(false)
		expect(join.Late).toEqual({ Delta = false, DeltaApply = false, Items = true })
		join.Sim.Server.Ask.Handle(function(_player, n)
			return { { name = "z", hp = n } }
		end)
		local answer = join.Sim.Await(function()
			return join.Faces.Ask.Invoke(7)
		end, 120)
		expect(answer).toEqual({ { name = "z", hp = 7 } })
	end)

	itLune("a tuple whose second argument is such an array: the client loads Codec/Items after Ready", function()
		local join = joinFresh("TupleItems")
		expect(join.AtStart.Items).toBe(false)
		expect(join.Late).toEqual({ Delta = false, DeltaApply = false, Items = true })
		local got = {}
		join.Faces.Team.On(function(code, roster)
			table.insert(got, { code, roster })
		end)
		join.Sim.Server.Team.Fire(join.Player, 3, { { name = "q", hp = 9 } })
		Harness.StepUntil(join.Sim, function()
			return got[1] ~= nil
		end, 120, "the tuple")
		expect(got[1]).toEqual({ 3, { { name = "q", hp = 9 } } })
	end)

	itLune("an array of optional structs (a presence bitmap) never reaches Codec/Items", function()
		local join = joinFresh("OptionalItems")
		expect(join.Late).toEqual({ Delta = false, DeltaApply = false, Items = false })
		local got = {}
		join.Faces.Slots.On(function(slots)
			table.insert(got, slots)
		end)
		join.Sim.Server.Slots.Fire(join.Player, { { name = "a", hp = 1 }, { name = "c", hp = 3 } })
		Harness.StepUntil(join.Sim, function()
			return got[1] ~= nil
		end, 120, "the slots")
		expect(got[1]).toEqual({ { name = "a", hp = 1 }, { name = "c", hp = 3 } })
		expect(join.Loaded(Codec.Items)).toBe(false)
	end)

	itLune("such an array nested in a struct: loaded after Ready, which its first decode loads otherwise", function()
		local squad = { tag = 5, team = { { name = "n", hp = 4 }, { name = "mm", hp = 250 } } }
		for _, noPreload in { false, true } do
			local join = joinFresh("NestedItems", noPreload)
			expect(join.AtStart).toEqual({ Delta = false, DeltaApply = false, Items = false })
			local got = {}
			join.Faces.Squad.On(function(value)
				table.insert(got, value)
			end)
			expect(join.Loaded(Codec.Items)).toBe(not noPreload)
			join.Sim.Server.Squad.Fire(join.Player, squad)
			Harness.StepUntil(join.Sim, function()
				return got[1] ~= nil
			end, 120, "the squad")
			expect(got[1]).toEqual(squad)
			expect(join.Loaded(Codec.Items)).toBe(true)
		end
	end)
end)
