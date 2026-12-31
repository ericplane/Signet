--!nonstrict
-- These games vary when players join, leave and return and when either side restarts.
-- For a longer run use the following command.
-- lune run lune/play-lives -- --games=2000 --seed=1000 --shrink
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local Lives = require(script.Parent.Lives)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local Net, MockNet, Runtime = Harness.Net, Harness.MockNet, Harness.Internal.Runtime
local t = Net.T

local Bundle = Net.Define("LivesSpec", {
	Up = Net.ToServer(t.U32),
	Down = Net.ToClient(t.U32),
	Ask = Net.Call(t.U32, t.U32, { Timeout = 20 }),
	Tell = Net.CallClient(t.U32, t.U32, { Timeout = 20 }),
})
local RECORD = Harness.Internal.BundleRecord(Bundle)

-- Replace the server runtime or one player's runtime with a fresh one.
local function nextRuntime(sim, mode: string, player: any?): (any, any)
	local mock = sim._MockNet
	local seams = if player ~= nil then MockNet.ClientSeams(mock, player) else MockNet.ServerSeams(mock)
	local rt = Runtime.New({
		Realm = if player ~= nil then "Client" else "Server",
		Name = "Next",
		Transport = seams.Transport,
		Clock = seams.Clock,
		Scheduler = seams.Scheduler,
		Entropy = seams.Entropy,
		Host = seams.Host,
		Config = if player == nil then { Profile = { Mode = mode } } else nil,
	})
	Runtime.Register(rt, RECORD)
	Runtime.Start(rt)
	return rt, Harness.Internal.Faces.Build(rt, RECORD, if player ~= nil then "Client" else "Server")
end

describe("random lives", function()
	for batch = 0, 1 do
		it(`games {batch * 20 + 1} to {batch * 20 + 20} lose nothing, repeat nothing and leave nothing`, function()
			local broken = {}
			for seed = batch * 20 + 1, batch * 20 + 20 do
				for _, one in Lives.Play(Lives.Make(seed)).Broken do
					table.insert(
						broken,
						`{one.Promise}: {one.Detail} (lune run lune/play-lives -- --only={seed} --shrink)`
					)
				end
			end
			expect(broken).toEqual({})
		end, 60000)
	end
end)

describe("Net.Stop on a server with players", function()
	for _, mode in { "Off", "Integrity" } do
		for _, when in { "ready", "still greeting" } do
			it(`players who are {when} come to the next runtime by themselves (Mode {mode})`, function()
				local sim = Harness.SignetTest.Loopback(Bundle, {
					Mode = mode,
					Players = 0,
					Manual = true,
					Conditions = { Latency = 0.03 },
				})
				local player = sim.AddPlayer()
				local client, old = sim._ClientRuntime(player), sim._ServerRuntime
				local frames = 0
				while
					frames < 600
					and (if when == "ready" then not Runtime.IsReady(client) else old.Sessions[player].State ~= "Await")
				do
					sim.Run(1 / 60)
					frames += 1
				end
				Runtime.Stop(old)
				local new, face = nextRuntime(sim, mode)
				local heard = {}
				face.Up.On(function(_, n)
					table.insert(heard, n)
				end)
				sim.Run(1)
				expect(Runtime.IsReady(new, player)).toBe(true)
				sim.As(player).Up.Fire(7)
				sim.Run(0.2)
				expect(heard).toEqual({ 7 })
				expect(Runtime.Score(new, player)).toBeLessThan(5)
				Runtime.Stop(new)
				sim.Destroy()
			end)
		end
	end
end)

-- Both runtimes number their calls from 1.
describe("a handler that still works on a call of the runtime before", function()
	for _, mode in { "Off", "Integrity" } do
		for _, again in { "server", "client" } do
			it(`answers nothing the next {again} asks (Mode {mode})`, function()
				local sim = Harness.SignetTest.Loopback(Bundle, { Mode = mode, Conditions = { Latency = 0.03 } })
				local player = sim.Players[1]
				local working, done = {}, {}
				local function answer(n: number): number
					table.insert(working, n)
					while not done[n] do
						sim.Wait(0.1)
					end
					return n * 7
				end
				local results = {}
				local function ask(n: number, call: (n: number) -> any)
					sim.Spawn(function()
						results[n] = call(n)
					end)
				end
				local new
				if again == "server" then
					sim.As(player).Tell.Handle(answer)
					ask(1, function(n)
						return sim.Server.Tell.Try(player, n)
					end)
					sim.Run(0.1)
					Runtime.Stop(sim._ServerRuntime)
					local face
					new, face = nextRuntime(sim, mode)
					while not Runtime.IsReady(new, player) do
						sim.Step()
					end
					ask(2, function(n)
						return face.Tell.Try(player, n)
					end)
				else
					sim.Server.Ask.Handle(function(_, n)
						return (answer(n))
					end)
					ask(1, sim.As(player).Ask.Try)
					sim.Run(0.1)
					Runtime.Stop(sim._ClientRuntime(player))
					local face
					new, face = nextRuntime(sim, mode, player)
					while not Runtime.IsReady(new) do
						sim.Step()
					end
					ask(2, face.Ask.Try)
				end
				sim.Run(0.2)
				expect(working).toEqual({ 1, 2 })
				local first = { Ok = false, Error = "Disconnected" }
				done[1] = true
				sim.Run(0.3)
				expect(results).toEqual({ first })
				done[2] = true
				sim.Run(0.3)
				expect(results).toEqual({ first, { Ok = true, Value = 14 } })
				local callee = if again == "server" then sim._ClientRuntime(player) else sim._ServerRuntime
				local name = if again == "server" then "Tell" else "Ask"
				-- Four bytes account for one answer.
				expect(callee.Stats.Members[`LivesSpec.{name}`].BytesOut).toBe(4)
				local server = if again == "server" then new else sim._ServerRuntime
				expect(server.PlayerStates[player].Strikes.RpcDuplicate).toBeNil()
				Runtime.Stop(new)
				sim.Destroy()
			end)
		end
	end
end)

describe("a thread cancelled while it waits for Ready", function()
	local function waits(timeout: number, seconds: number): { string }
		local sim = Harness.SignetTest.Loopback(Bundle, { Players = 0, Manual = true, Conditions = { Latency = 0.05 } })
		local player = sim.AddPlayer()
		local client = sim._ClientRuntime(player)
		local told = {}
		local function wait(name: string, limit: number)
			return sim.Spawn(function()
				table.insert(told, `{name} {(Runtime.WaitReady(client, nil, limit))}`)
			end)
		end
		local cancelled = wait("cancelled", timeout)
		wait("other", 10)
		sim.Run(1 / 60)
		coroutine.close(cancelled)
		sim.Run(seconds)
		sim.Destroy()
		return told
	end
	it("does not keep the others waiting", function()
		expect(waits(10, 2)).toEqual({ "other true" })
	end)
	it("is left alone at its timeout", function()
		expect(waits(0.05, 2)).toEqual({ "other true" })
	end)
end)
