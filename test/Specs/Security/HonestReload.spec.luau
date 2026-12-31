--!nonstrict
-- While everyone sends, reload the server and clients in random order as members
-- appear, disappear or change kind or type. No client should earn a strike. Once the
-- modules agree, delivery must resume.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Parent.Integration.Harness)

local it, expect, afterEach = JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T
local track = Harness.Tracker()
afterEach(track.Cleanup)

local FIRST, GAMES = 1, 12
local FAST = { RateLimit = { PerSecond = 500, Burst = 500 } }
local NAMES = { "A", "B", "C", "D", "E", "F" }

local TYPES = {
	{
		t.U8,
		function(rng)
			return rng:NextInteger(0, 255)
		end,
	},
	{
		t.U32,
		function(rng)
			return rng:NextInteger(0, 4e9)
		end,
	},
	{
		t.String(40),
		function(rng)
			return string.rep("x", rng:NextInteger(0, 40))
		end,
	},
	{
		{ id = t.U16, on = t.Bool, tags = t.Array(t.U8, 4) },
		function(rng)
			return { id = rng:NextInteger(0, 9999), on = rng:NextNumber() < 0.5, tags = { rng:NextInteger(0, 9) } }
		end,
	},
	{
		t.Map(t.U8, t.String(4)),
		function(rng)
			return { [rng:NextInteger(0, 9)] = "a", [rng:NextInteger(10, 19)] = "bc" }
		end,
	},
}

local function options(delivery: string): any
	return { Delivery = delivery, RateLimit = FAST.RateLimit }
end

local KINDS = {
	ToServer = function(schema)
		return Net.ToServer(schema, FAST)
	end,
	Shots = function(schema)
		return Net.ToServer(schema, options("Unreliable"))
	end,
	Aims = function(schema)
		return Net.ToServer(schema, options("Latest"))
	end,
	ToClient = function(schema)
		return Net.ToClient(schema)
	end,
	Newest = function(schema)
		return Net.ToClient(schema, { Delivery = "Latest" })
	end,
	Duplex = function(schema)
		return Net.Duplex(schema, FAST)
	end,
	Call = function(schema)
		return Net.Call(schema, schema, FAST)
	end,
	CallClient = function(schema)
		return Net.CallClient(schema, schema)
	end,
	Value = function(schema)
		return Net.Value(schema)
	end,
}
local KIND_NAMES = {}
for kind in KINDS do
	table.insert(KIND_NAMES, kind)
end
table.sort(KIND_NAMES)

-- A revision assigns a kind and type to each name it keeps.
local function revise(rng: any, before: any?): any
	local plan = {}
	for _, name in NAMES do
		local old = if before ~= nil then before[name] else nil
		if old ~= nil and rng:NextNumber() < 0.5 then
			plan[name] = old
		elseif rng:NextNumber() < 0.75 then
			local typed = if old ~= nil and rng:NextNumber() < 0.5 then old.Type else rng:NextInteger(1, #TYPES)
			plan[name] = { Kind = KIND_NAMES[rng:NextInteger(1, #KIND_NAMES)], Type = typed }
		end
	end
	return plan
end

local function build(plan: any)
	local members: any = { Always = Net.ToServer(t.U8, FAST) }
	for name, member in plan do
		members[name] = KINDS[member.Kind](TYPES[member.Type][1])
	end
	return Net.Define("HonestReload", members)
end

local FROM_CLIENT = { ToServer = true, Shots = true, Aims = true, Duplex = true }
local FROM_SERVER = { ToClient = true, Newest = true, Duplex = true }

-- Each realm keeps its current module and every face it has held.
local function side(rt: any, realm: string, player: any?)
	local self = { Heard = {}, Faces = {}, Conns = {}, Plan = nil }
	function self.Load(plan: any)
		rt.Studio = true
		for _, conn in self.Conns do
			conn:Disconnect() -- disconnect the outgoing scripts
		end
		table.clear(self.Conns)
		local record = Harness.Internal.BundleRecord(build(plan))
		Harness.Internal.Runtime.Register(rt, record)
		local face = Harness.Internal.Faces.Build(rt, record, realm)
		self.Plan, self.Face = plan, face
		table.insert(self.Faces, { Plan = plan, Face = face })
		for name, member in plan do
			local listens = if realm == "Server" then FROM_CLIENT else FROM_SERVER
			if listens[member.Kind] then
				local conn = face[name].On(function(...)
					local n = select("#", ...)
					table.insert(self.Heard, { name, (select(n, ...)), if n == 2 then (...) else nil })
				end)
				table.insert(self.Conns, conn)
			elseif member.Kind == (if realm == "Server" then "Call" else "CallClient") then
				local conn = face[name].Handle(function(...)
					return (select(if realm == "Server" then 2 else 1, ...))
				end)
				table.insert(self.Conns, conn)
			end
		end
	end
	--- Sends through a randomly chosen current or earlier face.
	function self.Send(rng: any, players: { any })
		local entry = self.Faces[if rng:NextNumber() < 0.7 then #self.Faces else rng:NextInteger(1, #self.Faces)]
		local name = NAMES[rng:NextInteger(1, #NAMES)]
		local member = entry.Plan[name]
		if member == nil then
			return
		end
		local face, value = entry.Face[name], TYPES[member.Type][2](rng)
		local to = players[rng:NextInteger(1, #players)]
		task.spawn(function()
			if realm == "Client" then
				if FROM_CLIENT[member.Kind] then
					pcall(face.Fire, value)
				elseif member.Kind == "Call" then
					pcall(face.Invoke, value)
				end
			elseif FROM_SERVER[member.Kind] then
				pcall(face.FireAll, value)
			elseif member.Kind == "CallClient" then
				pcall(face.Invoke, to, value)
			elseif member.Kind == "Value" then
				pcall(
					if rng:NextNumber() < 0.5 then face.Set else face.SetFor,
					if rng:NextNumber() < 0.5 then value else to,
					value
				)
			end
		end)
	end
	self.Player = player
	return self
end

local function play(seed: number, mode: string)
	local rng = Random.new(seed)
	local plan = revise(rng, nil)
	local sim =
		track.Loopback(build(plan), { Mode = mode, Players = 2, Conditions = { Latency = rng:NextNumber() * 0.05 } })
	for _, player in sim.Players do
		Harness.Join(sim, player)
	end
	local server = side(Harness.Server(sim), "Server")
	local clients = {}
	for i, player in sim.Players do
		clients[i] = side(Harness.Client(sim, player), "Client", player)
	end
	local all = { server, clients[1], clients[2] }
	for _, one in all do
		one.Load(plan)
	end
	for _ = 1, rng:NextInteger(2, 6) do
		if rng:NextNumber() < 0.7 then
			plan = revise(rng, plan)
		end
		for _ = 1, rng:NextInteger(0, 4) do
			for _ = 1, rng:NextInteger(0, 6) do
				all[rng:NextInteger(1, 3)].Send(rng, sim.Players)
			end
			Harness.Frames(sim, rng:NextInteger(0, 12))
		end
		-- Choose a side independently for each reload so some sides can fall behind.
		local n = rng:NextInteger(1, 3)
		for _ = 1, n do
			all[rng:NextInteger(1, 3)].Load(plan)
			for _ = 1, rng:NextInteger(0, 3) do
				all[rng:NextInteger(1, 3)].Send(rng, sim.Players)
			end
			Harness.Frames(sim, rng:NextInteger(0, 8))
		end
	end
	rng:Shuffle(all)
	for _, one in all do
		one.Load(plan)
		all[rng:NextInteger(1, 3)].Send(rng, sim.Players)
		Harness.Frames(sim, rng:NextInteger(0, 20))
	end
	Harness.Frames(sim, 90)

	-- Once every side has the same revision, count fresh deliveries to check that each
	-- arrives exactly once.
	for _, one in all do
		table.clear(one.Heard)
	end
	local wanted: { [any]: any } = { [server] = {}, [clients[1]] = {}, [clients[2]] = {} }
	local answers, asked = {}, {}
	for _, name in NAMES do
		local member = plan[name]
		if member == nil then
			continue
		end
		local value = TYPES[member.Type][2](rng)
		if FROM_CLIENT[member.Kind] then
			for _, client in clients do
				client.Face[name].Fire(value)
				table.insert(wanted[server], { name, value, client.Player })
			end
		end
		if FROM_SERVER[member.Kind] then
			server.Face[name].FireAll(value)
			for _, client in clients do
				table.insert(wanted[client], { name, value })
			end
		end
		if member.Kind == "Call" or member.Kind == "CallClient" then
			for i, client in clients do
				local face = if member.Kind == "Call" then client.Face[name] else server.Face[name]
				asked[`{name}{i}`] = value
				task.spawn(function()
					answers[`{name}{i}`] = if member.Kind == "Call"
						then face.Invoke(value)
						else face.Invoke(client.Player, value)
				end)
			end
		elseif member.Kind == "Value" then
			server.Face[name].Set(value)
			for i, client in clients do
				server.Face[name].ClearFor(client.Player)
				asked[`{name}{i}`] = value
			end
		end
	end
	Harness.Frames(sim, 60)
	for name, member in plan do
		if member.Kind == "Value" then
			for i, client in clients do
				answers[`{name}{i}`] = client.Face[name].Get()
			end
		end
	end
	local function sorted(list: { any }): { any }
		table.sort(list, function(a, b)
			local x, y = a[1] .. tostring(a[3]), b[1] .. tostring(b[3])
			return x < y
		end)
		return list
	end
	for i, one in { server, clients[1], clients[2] } do
		expect({ seed, i, sorted(one.Heard) }).toEqual({ seed, i, sorted(wanted[one]) })
	end
	expect({ seed, answers }).toEqual({ seed, asked })
	for i, player in sim.Players do
		expect({ seed, i, Harness.PlayerState(sim, player).Strikes }).toEqual({ seed, i, {} })
	end
	track.Cleanup()
end

it("a call that waited for its handler does not reach one with other types", function()
	local function plan(typed: number)
		return {
			A = { Kind = "Call", Type = typed },
			B = { Kind = "CallClient", Type = typed },
			-- C and D keep their types across the reload.
			C = { Kind = "Call", Type = 1 },
			D = { Kind = "CallClient", Type = 1 },
		}
	end
	local sim = track.Loopback(build(plan(1)), { Players = 1 })
	local player = sim.Players[1]
	Harness.Join(sim, player)
	local before = Harness.Internal.BundleRecord(build(plan(1)))
	local after = Harness.Internal.BundleRecord(build(plan(3)))
	local got, kept, results = {}, {}, {}
	local sides = { Server = Harness.Server(sim), Client = Harness.Client(sim, player) }
	local faces: any = {}
	for realm, rt in sides do
		rt.Studio = true
		Harness.Internal.Runtime.Register(rt, before)
		faces[realm] = Harness.Internal.Faces.Build(rt, before, realm)
	end
	Harness.Frames(sim, 30)
	task.spawn(function()
		results.A = faces.Client.A.Try(7).Error
	end)
	task.spawn(function()
		results.B = faces.Server.B.Try(player, 7).Error
	end)
	task.spawn(faces.Client.C.Try, 7)
	task.spawn(faces.Server.D.Try, player, 7)
	Harness.Frames(sim, 10)
	for realm, rt in sides do
		Harness.Internal.Runtime.Register(rt, after)
		local face = Harness.Internal.Faces.Build(rt, after, realm)
		face[if realm == "Server" then "A" else "B"].Handle(function(...)
			table.insert(got, { realm, ... })
			return "x"
		end)
		face[if realm == "Server" then "C" else "D"].Handle(function()
			table.insert(kept, realm)
			return 1
		end)
	end
	Harness.Frames(sim, 60)
	expect(got).toEqual({})
	expect(#kept).toBe(2)
	expect(results.A).never.toBeNil()
	expect(results.B).never.toBeNil()
end)

for _, mode in Harness.Modes do
	it(`{mode}: random reloads strike no one, and everything works after them`, function()
		for seed = FIRST, FIRST + GAMES - 1 do
			play(seed, mode)
		end
	end)
end
