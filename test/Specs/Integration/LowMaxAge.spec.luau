--!nonstrict
-- LowMaxAge measures elapsed time. A stall can refill the byte budget while a queued
-- Low record grows too old to send.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local AIR = require(ReplicatedStorage.Packages.Signet.Sched.Stream).Air
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local Bundle = Net.Define("IntegrationLowMaxAge", {
	NormalBig = Net.ToClient(t.Buffer(25000)),
	LowSmall = Net.ToClient(t.Buffer(100), { Priority = "Low" }),
	LowBcast = Net.ToClient(t.Buffer(20000), { Priority = "Low", Broadcast = "Always" }),
	LowAuto = Net.ToClient(t.U8, { Priority = "Low" }),
	LowTick = Net.ToClient(t.U8, { Priority = "Low", Broadcast = "Always" }),
})

local track = Harness.Tracker()
afterEach(track.Cleanup)

describe("Server.LowMaxAge", function()
	it("honors LowMaxAge longer than 128 frames (> 2.13 s at 60 Hz)", function()
		local sim = track.Loopback(Bundle, {
			Players = 1,
			Config = {
				Server = {
					LowMaxAge = 10,
					OutboundBytesPerSecond = 200,
					OutboundBurst = 200,
				},
			},
		})
		local alice = sim.Players[1]
		local gotLow = 0
		sim.As(alice).LowSmall.On(function()
			gotLow += 1
		end)
		sim.Server.NormalBig.Fire(alice, buffer.create(25000))
		sim.Server.LowSmall.Fire(alice, buffer.create(100))
		-- Three seconds covers 180 frames, well within LowMaxAge of 10 seconds.
		sim.Run(3.0)
		sim.ServerNet.Configure({ Server = { OutboundBytesPerSecond = 200000, OutboundBurst = 200000 } })
		sim.Run(1.0)
		expect(gotLow).toBe(1)
		expect(sim.ServerNet.Stats().Security.LowShed).toBe(0)
	end)

	local function broadcasts(server: { [string]: number })
		local sim = track.Loopback(Bundle, { Players = 1, Config = { Server = server } })
		local got = { N = 0 }
		sim.As(sim.Players[1]).LowBcast.On(function()
			got.N += 1
		end)
		return sim, got
	end

	-- Broadcasts over 16 KB wait while the players are in debt. The burst also
	-- limits frame size, so a 20,000-byte record takes two frames with a burst of
	-- 100 and one with 40,000.
	for burst, sent in { [100] = 1, [40000] = 2 } do
		it(`sheds a Low broadcast that waits longer than LowMaxAge (burst {burst})`, function()
			local sim, got = broadcasts({ LowMaxAge = 0.05, OutboundBytesPerSecond = 100, OutboundBurst = burst })
			for _ = 1, sent + 1 do
				sim.Server.LowBcast.FireAll(buffer.create(20000))
				sim.Step(1)
			end
			sim.Run(0.5)
			sim.ServerNet.Configure({ Server = { OutboundBytesPerSecond = 200000, OutboundBurst = 200000 } })
			sim.Run(1.0)
			expect(got.N).toBe(sent)
			expect(sim.ServerNet.Stats().Security.LowShed).toBe(1)
		end)
	end

	it("sheds one that became too old in a stall, though the stall filled the budget again", function()
		local sim, got = broadcasts({ LowMaxAge = 0.5, OutboundBytesPerSecond = 21000, OutboundBurst = 21000 })
		for _ = 1, 3 do
			sim.Server.LowBcast.FireAll(buffer.create(20000))
			sim.Step(1)
		end
		expect(got.N).toBe(2)
		expect(sim.ServerNet.Stats().Security.LowShed).toBe(0)
		sim.Stall(120)
		sim.Run(3)
		expect(got.N).toBe(2)
		expect(sim.ServerNet.Stats().Security.LowShed).toBe(1)
	end)

	-- A resting server sends immediately. Otherwise the next Heartbeat sends
	-- after a server walk.
	local function untilResting(sim, wanted: boolean)
		local S = Harness.Server(sim).Sched
		for _, state in { true, wanted } do
			Harness.StepUntil(sim, function()
				return S.Air[AIR.RESTING] == state
			end, 120, `Resting is {state}`)
		end
	end

	for _, mode in Harness.Modes do
		it(`sheds a broadcast and a unicast alike when their first flush comes after a stall ({mode})`, function()
			for _, case in { { true, 0.5, 90 }, { false, 0.5, 90 }, { false, 0.05, 6 } } do
				-- A lone broadcast can take a shorter path.
				local both, age, stall = table.unpack(case)
				local sim =
					track.Loopback(Bundle, { Players = 2, Mode = mode, Config = { Server = { LowMaxAge = age } } })
				local got, team = 0, sim.ServerNet.Group("Team")
				for _, player in sim.Players do
					team:Add(player)
					for _, name in { "LowSmall", "LowBcast", "LowAuto" } do
						sim.As(player)[name].On(function()
							got += 1
						end)
					end
				end
				-- The first sends arm the members.
				for _, after in { 0, stall } do
					got = 0
					untilResting(sim, false)
					sim.Server.LowBcast.FireAll(buffer.create(10))
					if both then
						sim.Server.LowSmall.Fire(sim.Players[1], buffer.create(1))
						sim.Server.LowAuto.FireAll(1) -- one copy per player
						sim.Server.LowSmall.FireGroup(team, buffer.create(1)) -- per member
					end
					sim.Stall(after)
					sim.Run(2)
					expect(got).toBe(if after > 0 then 0 elseif both then 7 else 2)
				end
				expect(sim.ServerNet.Stats().Security.LowShed).toBe(if both then 6 else 1)
			end
		end)

		it(`keeps one sent right after a stall, before the server's next Heartbeat ({mode})`, function()
			for _, calm in { true, false } do
				local sim =
					track.Loopback(Bundle, { Players = 1, Mode = mode, Config = { Server = { LowMaxAge = 0.25 } } })
				local alice = sim.Players[1]
				local got = {}
				for _, name in { "LowSmall", "LowBcast", "LowAuto", "LowTick" } do
					sim.As(alice)[name].On(function()
						table.insert(got, name)
					end)
				end
				local team = sim.ServerNet.Group("Team")
				team:Add(alice)
				-- The first sends arm the members.
				for _, stall in { 0, 60 } do
					untilResting(sim, calm)
					sim.Stall(stall)
					Harness.Frames(sim, stall)
					sim.Server.LowSmall.Fire(alice, buffer.create(1))
					sim.Server.LowSmall.FireGroup(team, buffer.create(1))
					sim.Server.LowBcast.FireAll(buffer.create(1))
					sim.Server.LowTick.FireAll(1)
					sim.Server.LowAuto.FireAll(1)
					sim.Run(1)
					table.sort(got)
					expect(got).toEqual({ "LowAuto", "LowBcast", "LowSmall", "LowSmall", "LowTick" })
					expect(sim.ServerNet.Stats().Security.LowShed).toBe(0)
					table.clear(got)
				end
			end
		end)

		it(`sheds the one event of a frame that a stall made too old ({mode})`, function()
			local sim = track.Loopback(Bundle, { Players = 1, Mode = mode, Config = { Server = { LowMaxAge = 1 } } })
			local alice, got = sim.Players[1], 0
			sim.As(alice).LowSmall.On(function()
				got += 1
			end)
			for i, stall in { 20, 90 } do
				untilResting(sim, false)
				sim.Server.LowSmall.Fire(alice, buffer.create(1))
				sim.Stall(stall)
				sim.Run(2)
				expect(got).toBe(1)
				expect(sim.ServerNet.Stats().Security.LowShed).toBe(i - 1)
			end
		end)

		it(`tells a record's age by its own send, not by a later one ({mode})`, function()
			local sim = track.Loopback(Bundle, { Players = 1, Mode = mode, Config = { Server = { LowMaxAge = 3 } } })
			local alice = sim.Players[1]
			local got = {}
			sim.As(alice).LowSmall.On(function(b)
				table.insert(got, buffer.len(b))
			end)
			sim.Step(4)
			local session = Harness.Session(sim, alice)
			local budgets = { session.Bucket, session.Reserve }
			local rates = { budgets[1].Rate, budgets[2].Rate }
			-- Stop both buckets so neither send can leave before the age check.
			for _, budget in budgets do
				budget.Rate, budget.Tokens = 0, 0
			end
			sim.Server.LowSmall.Fire(alice, buffer.create(1))
			Harness.Frames(sim, 128)
			sim.Server.LowSmall.Fire(alice, buffer.create(2))
			sim.Stall(90)
			Harness.Frames(sim, 90)
			for i, budget in budgets do
				budget.Rate, budget.Tokens = rates[i], 1000
			end
			sim.Step(4)
			expect(got).toEqual({ 2 })
			expect(sim.ServerNet.Stats().Security.LowShed).toBe(1)
		end)
	end
end)
