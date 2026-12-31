--!nonstrict
-- Seeded traffic exercises reliable ordering through loss, jitter and reordering.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local Rng = require(ReplicatedStorage.DevPackages.SignetTest.Rng)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local Bundle = Net.Define("IntegrationSoak", {
	Up = Net.ToServer({ stream = t.U8, n = t.U32 }, { RateLimit = { PerSecond = 120, Burst = 240 } }),
	Down = Net.ToClient({ stream = t.U8, n = t.U32 }),
	All = Net.ToClient(t.U32, { Broadcast = "Always" }),
	Small = Net.ToClient(t.U32),
	Blip = Net.ToClient(t.U32, { Delivery = "Unreliable" }),
	Tap = Net.ToServer(t.U32, { Delivery = "Unreliable" }),
	Pos = Net.ToClient({ id = t.U8, n = t.U32 }, { Delivery = "Latest", LatestKey = "id" }),
	Echo = Net.Call(t.U32, t.U32),
	Score = Net.Value(t.U32),
})

local track = Harness.Tracker()
afterEach(track.Cleanup)

local CONDITIONS = { Latency = 0.08, Jitter = 0.04, Loss = 0.2, Duplicate = 0.2, Reorder = 0.2 }

for _, mode in Harness.Modes do
	describe(`a degraded network in Mode {mode}`, function()
		it(
			"keeps reliable traffic exact and unreliable traffic deduplicated under loss, duplication and reordering",
			function()
				local sim = track.Loopback(Bundle, { Mode = mode, Players = 2, Seed = 11, Conditions = CONDITIONS })
				local alice = sim.Players[1]
				local up, down, all, blips, taps = {}, {}, {}, {}, {}
				local latest = {}
				sim.Server.Up.On(function(_, v)
					table.insert(up, v.n)
				end)
				sim.Server.Tap.On(function(_, v)
					table.insert(taps, v)
				end)
				local client = sim.As(alice)
				client.Down.On(function(v)
					table.insert(down, v.n)
				end)
				client.All.On(function(v)
					table.insert(all, v)
				end)
				client.Blip.On(function(v)
					table.insert(blips, v)
				end)
				client.Pos.On(function(v)
					local last = latest[v.id]
					expect(last == nil or v.n > last).toBe(true)
					latest[v.id] = v.n
				end)
				sim.Server.Echo.Handle(function(_, v)
					return v + 1
				end)
				local calls = {}
				for i = 1, 120 do
					client.Up.Fire({ stream = 1, n = i })
					client.Tap.Fire(i)
					sim.Server.Down.Fire(alice, { stream = 1, n = i })
					sim.Server.All.FireAll(i)
					sim.Server.Blip.Fire(alice, i)
					sim.Server.Pos.Fire(alice, { id = i % 3, n = i })
					if i % 10 == 0 then
						sim.Spawn(function()
							calls[i] = client.Echo.Try(i)
						end)
					end
					Harness.Frames(sim, 1)
				end
				sim.Run(5)
				local function exact(list, n)
					expect(#list).toBe(n)
					for k, v in list do
						expect(v).toBe(k)
					end
				end
				exact(up, 120)
				exact(down, 120)
				exact(all, 120)
				local function unique(list)
					local seen = {}
					for _, v in list do
						expect(seen[v]).toBeNil()
						seen[v] = true
					end
				end
				unique(blips)
				unique(taps)
				expect(#blips < 120).toBe(true)
				expect(#blips > 40).toBe(true)
				for i = 10, 120, 10 do
					expect(calls[i]).toEqual({ Ok = true, Value = i + 1 })
				end
				expect(#sim.Violations(alice)).toBe(0)
			end
		)
	end)
end

describe("soak", function()
	for _, mode in Harness.Modes do
		it(
			`survives a seeded random mix of traffic, joins and leaves with no loss and no strike (Mode {mode})`,
			function()
				local rng = Rng.New(1234)
				local sim = track.Loopback(Bundle, {
					Mode = mode,
					Players = 4,
					Seed = 99,
					Conditions = { Latency = 0.03, Jitter = 0.02 },
				})
				-- Track arrivals and the next reliable sequence number separately for
				-- each player and stream.
				local state = {}
				local function watch(player)
					local s = { Sent = 0, Got = {}, Down = 0, DownGot = {}, Small = {}, Joined = true }
					state[player] = s
					local client = sim.As(player)
					client.Down.On(function(v)
						table.insert(s.DownGot, v.n)
					end)
					client.Small.On(function(v)
						table.insert(s.Small, v)
					end)
					return s
				end
				for _, p in sim.Players do
					watch(p)
				end
				sim.Server.Up.On(function(player, v)
					local s = state[player]
					if s ~= nil then
						table.insert(s.Got, v.n)
					end
				end)
				sim.Server.Echo.Handle(function(_, v)
					if v % 7 == 0 then
						Harness.Server(sim).Scheduler.Wait(0.2)
					end
					return v * 2
				end)
				local pending, settled = 0, 0
				local joins, leaves = 0, 0
				local smallSeq = 0
				for frame = 1, 900 do
					local players = table.clone(sim.Players)
					for _, p in players do
						local s = state[p]
						local roll = Rng.Float(rng)
						if roll < 0.5 then
							s.Sent += 1
							sim.As(p).Up.Fire({ stream = 1, n = s.Sent })
						end
						if roll < 0.3 then
							s.Down += 1
							sim.Server.Down.Fire(p, { stream = 2, n = s.Down })
						end
						if roll > 0.97 then
							pending += 1
							local client = sim.As(p)
							local v = math.floor(Rng.Float(rng) * 1000)
							sim.Spawn(function()
								local r = client.Echo.Try(v)
								if r.Ok then
									expect(r.Value).toBe(v * 2)
								else
									expect(r.Error).toBe("Disconnected")
								end
								settled += 1
							end)
						end
					end
					if frame % 3 == 0 then
						smallSeq += 1
						sim.Server.Small.FireAll(smallSeq)
					end
					if frame % 25 == 0 then
						sim.Server.Score.Set(frame)
					end
					local roll = Rng.Float(rng)
					if roll < 0.01 and #sim.Players > 2 then
						local leaving = sim.Players[1 + math.floor(Rng.Float(rng) * #sim.Players)]
						state[leaving].Joined = false
						sim.RemovePlayer(leaving)
						leaves += 1
					elseif roll > 0.99 and #sim.Players < 8 then
						local joined = sim.AddPlayer()
						watch(joined)
						joins += 1
					end
					Harness.Frames(sim, 1)
				end
				sim.Run(6)
				expect(settled).toBe(pending)
				expect(joins > 0 and leaves > 0).toBe(true)
				for player, s in state do
					if s.Joined then
						expect(#s.Got).toBe(s.Sent)
						for k, v in s.Got do
							expect(v).toBe(k)
						end
						expect(#s.DownGot).toBe(s.Down)
						for k, v in s.DownGot do
							expect(v).toBe(k)
						end
						-- Unicast copies of FireAll must form an unbroken sequence
						-- through the last send.
						for k = 2, #s.Small do
							expect(s.Small[k]).toBe(s.Small[k - 1] + 1)
						end
						expect(s.Small[#s.Small]).toBe(smallSeq)
						expect(sim.As(player).Score.Get()).toBe(900)
						expect(#sim.Violations(player)).toBe(0)
					end
				end
			end
		)
	end
end)
