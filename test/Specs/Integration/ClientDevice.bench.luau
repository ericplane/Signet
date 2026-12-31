--!nonstrict
-- The benchmark times sends, Heartbeats and receives on one player's device. Each runs
-- on a fresh thread as in the engine. With --set=Evict=32 the benchmark copies 32 MB
-- before each to evict cached data.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

-- selene: allow(global_usage) -- lune/bench-run --set=Name=value (absent elsewhere)
local settings = (_G :: any).SignetBench or {}
local EVICT = (tonumber(settings.Evict) or 0) * 1048576
local clock = os.clock
local LARGE = buffer.create(math.max(EVICT, 65536))
local PART = buffer.create(65536)

local function evict()
	for at = 0, EVICT - 65536, 65536 do
		buffer.copy(PART, 0, LARGE, at, 65536)
	end
end

local function setup(require, _mode)
	local Net = require(ReplicatedStorage.Packages.Signet)
	local SignetTest = require(ReplicatedStorage.DevPackages.SignetTest)
	local t = Net.T
	local rate = { PerSecond = 600, Burst = 1200 }
	local Who = t.Struct({ id = t.U8, pos = t.Vector3(), yaw = t.Angle })
	local Hit = t.Struct({ id = t.U16, pos = t.Vector3() })
	local bundle = Net.Define("ClientDeviceBench", {
		Slot = Net.ToServer(t.U8, { RateLimit = rate }),
		Coins = Net.ToServer(t.U32, { RateLimit = rate }),
		Aim = Net.ToServer(t.Vector3(), { RateLimit = rate }),
		Emote = Net.ToServer(t.Literal("Wave", "Dance", "Point"), { RateLimit = rate }),
		Say = Net.ToServer(t.String(24), { RateLimit = rate }),
		Hit = Net.ToServer(Hit, { RateLimit = rate }),
		Move = Net.ToServer(Who, { Delivery = "Latest", RateLimit = rate }),
		Damage = Net.ToClient(Hit),
		Others = Net.ToClient(Who, { Delivery = "Latest", LatestKey = "id" }),
	}, { Audience = "Everyone" })
	local sim = SignetTest.Loopback(bundle, {
		Players = 1,
		Seed = 7,
		Config = { Server = { OutboundBytesPerSecond = 8388608, OutboundBurst = 16777216, MemoryCeiling = 67108864 } },
	})
	local player = sim.Players[1]
	local C = sim.As(player)
	C.Damage.On(function() end)
	C.Others.On(function() end)
	sim.Step(200)
	local state = { Sim = sim, Player = player, C = C, S = sim.Server, Spent = 0 }
	sim._MockNet.Probe = {
		Enter = function(endpoint, kind)
			if endpoint == nil or endpoint.Realm == "Server" then
				return nil
			end
			if kind ~= "defer" then
				evict()
			end
			return clock()
		end,
		Leave = function(began)
			if began ~= nil then
				state.Spent += clock() - began
			end
		end,
	}
	return state
end

-- Measure device time in seconds over n frames, sending with up and
-- receiving what down sends.
local function frames(state, n: number, up, down): number
	state.Spent = 0
	for i = 1, n do
		if down ~= nil then
			down(state, i)
		end
		if up ~= nil then
			evict()
			task.spawn(function()
				local began = clock()
				up(state.C, i)
				state.Spent += clock() - began
			end)
		end
		state.Sim.Step(1)
	end
	return state.Spent
end

local function at(i: number): Vector3
	return Vector3.new(i, 2, 3)
end
local function who(id: number, i: number)
	return { id = id, pos = at(i), yaw = 1 }
end
local UP = {
	{
		"a U8",
		function(C, i)
			C.Slot.Fire(i % 256)
		end,
	},
	{
		"a U32",
		function(C, i)
			C.Coins.Fire(i)
		end,
	},
	{
		"a Vector3",
		function(C, i)
			C.Aim.Fire(at(i))
		end,
	},
	{
		"a Literal",
		function(C)
			C.Emote.Fire("Dance")
		end,
	},
	{
		"a String",
		function(C)
			C.Say.Fire("hello there")
		end,
	},
	{
		"a struct",
		function(C, i)
			C.Hit.Fire({ id = i % 65536, pos = at(i) })
		end,
	},
	{
		"a Latest struct",
		function(C, i)
			C.Move.Fire(who(1, i))
		end,
	},
	{
		"five Vector3",
		function(C, i)
			for _ = 1, 5 do
				C.Aim.Fire(at(i))
			end
		end,
	},
	{
		"five Strings",
		function(C)
			for _ = 1, 5 do
				C.Say.Fire("hello there")
			end
		end,
	},
	{
		"four kinds",
		function(C, i)
			C.Slot.Fire(i % 256)
			C.Aim.Fire(at(i))
			C.Coins.Fire(i)
			C.Emote.Fire("Wave")
		end,
	},
}
local function hits(n: number)
	return function(state, i)
		for _ = 1, n do
			state.S.Damage.Fire(state.Player, { id = i % 65536, pos = at(i) })
		end
	end
end
local function others(state, i)
	for id = 1, 30 do
		state.S.Others.Fire(state.Player, who(id, i))
	end
end

local cases = {}
local function add(name: string, up, down)
	table.insert(cases, {
		Name = `{name} (per frame)`,
		Iterations = 60,
		Run = function(state, n)
			return frames(state, n, up, down)
		end,
	})
end
add("nothing", nil, nil)
for _, case in UP do
	add(`sends {case[1]}`, case[2], nil)
end
add("hears one struct", nil, hits(1))
add("hears five structs", nil, hits(5))
add("hears 30 keys of a Latest event", nil, others)
add("a shooter's frame: moves, aims, hears 30 others and a hit", function(C, i)
	C.Move.Fire(who(1, i))
	C.Aim.Fire(at(i))
end, function(state, i)
	others(state, i)
	hits(1)(state, i)
end)

return {
	Name = `A player's device (Loopback{if EVICT > 0 then ", cold" else ""})`,
	Setup = setup,
	Cases = cases,
}
