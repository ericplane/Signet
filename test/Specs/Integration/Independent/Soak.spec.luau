--!nonstrict
-- Mixed traffic runs over a lossy connection. All reliable records must arrive.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Kit = require(script.Parent.Kit)
local MockNet = require(ReplicatedStorage.DevPackages.SignetTest.MockNet)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Kit.Net
local t = Net.T

local Arena = Net.Define("Arena", {
	Up = Net.ToServer({ seq = t.U32, note = t.String(16) }),
	Down = Net.ToClient({ seq = t.U32, hp = t.Int(0, 100) }),
	Small = Net.ToClient(t.U32), -- FireAll as unicast copies (<= 256 B)
	Big = Net.ToClient({ seq = t.U32, blob = t.Buffer(400) }), -- FireAll sealed once on the broadcast lane
	Team = Net.ToClient(t.U32),
	Blip = Net.ToClient(t.U32, { Delivery = "Unreliable" }),
	Tap = Net.ToServer(t.U32, { Delivery = "Unreliable" }),
	Pos = Net.ToClient({ id = t.U8, seq = t.U32 }, { Delivery = "Latest", LatestKey = "id" }),
	Aim = Net.ToServer(t.U32, { Delivery = "Latest" }),
	Echo = Net.Call(t.U32, t.U32),
	Ask = Net.CallClient(t.U32, t.U32, { Timeout = 5 }),
	Score = Net.Value(t.U32),
})

local track = Kit.Tracker()
afterEach(track.Cleanup)

local SECONDS = 60
local FPS = 60
local WARMUP = 10 * FPS

local blob = buffer.create(400)
for i = 0, 399 do
	buffer.writeu8(blob, i, (i * 31) % 256)
end
local blob399 = buffer.readu8(blob, 399)

-- Counters only (no growing lists), so the heap measures the engine, not the test's bookkeeping.
local function newLedger()
	return {
		UpSent = 0,
		UpGot = 0,
		DownSent = 0,
		DownGot = 0,
		SmallGot = 0,
		BigGot = 0,
		TeamGot = 0,
		BlipSent = 0,
		BlipGot = 0,
		BlipSeen = {},
		TapSent = 0,
		TapGot = 0,
		TapSeen = {},
		PosLast = {},
		AimLast = 0,
		AimGot = 0,
		Calls = 0,
		CallsOk = 0,
		Asks = 0,
		AsksOk = 0,
		OutOfOrder = 0,
	}
end

for _, mode in { "Integrity", "Off" } do
	describe(`a 60 s soak in Mode {mode}`, function()
		it("accounts for every reliable record exactly, and the heap and queues stay flat", function()
			local sim = track.Loopback(Arena, { Mode = mode, Players = 3, Seed = 4242, Conditions = Kit.Realistic })
			local players = table.clone(sim.Players)
			local alice, bob, carol = players[1], players[2], players[3]
			local ledger = {}
			for _, player in players do
				ledger[player] = newLedger()
			end
			local team = sim.ServerNet.Group("Team")
			team:Add(alice)
			team:Add(carol)

			local server = sim.Server
			server.Up.On(function(player, up)
				local l = ledger[player]
				l.UpGot += 1
				if up.seq ~= l.UpGot then
					l.OutOfOrder += 1
				end
			end)
			server.Tap.On(function(player, n)
				local l = ledger[player]
				if l.TapSeen[n] then
					l.OutOfOrder += 1
				end
				l.TapSeen[n] = true
				l.TapGot += 1
			end)
			server.Aim.On(function(player, n)
				local l = ledger[player]
				if n <= l.AimLast then
					l.OutOfOrder += 1
				end
				l.AimLast = n
				l.AimGot += 1
			end)
			server.Echo.Handle(function(_player, n)
				return n * 3
			end)

			local smallSent, bigSent, teamSent, scoreSet = 0, 0, 0, 0
			for _, player in players do
				local l = ledger[player]
				local client = sim.As(player)
				client.Down.On(function(down)
					l.DownGot += 1
					if down.seq ~= l.DownGot or down.hp ~= down.seq % 101 then
						l.OutOfOrder += 1
					end
				end)
				client.Small.On(function(n)
					l.SmallGot += 1
					if n ~= l.SmallGot then
						l.OutOfOrder += 1
					end
				end)
				client.Big.On(function(big)
					l.BigGot += 1
					if
						big.seq ~= l.BigGot
						or buffer.len(big.blob) ~= 400
						or buffer.readu8(big.blob, 399) ~= blob399
					then
						l.OutOfOrder += 1
					end
				end)
				client.Team.On(function(n)
					l.TeamGot += 1
					if n ~= l.TeamGot then
						l.OutOfOrder += 1
					end
				end)
				client.Blip.On(function(n)
					if l.BlipSeen[n] then
						l.OutOfOrder += 1
					end
					l.BlipSeen[n] = true
					l.BlipGot += 1
				end)
				client.Pos.On(function(pos)
					local last = l.PosLast[pos.id]
					if last ~= nil and pos.seq <= last then
						l.OutOfOrder += 1
					end
					l.PosLast[pos.id] = pos.seq
				end)
				client.Ask.Handle(function(n)
					return n + 1
				end)
			end

			local roots = { Server = sim._ServerRuntime, Network = sim._MockNet }
			for i, player in players do
				roots[`Client{i}`] = sim._ClientRuntime(player)
			end
			local censusAfterWarmup = nil
			local memoryAfterWarmup = {}
			for frame = 1, SECONDS * FPS do
				if frame == SECONDS * FPS then
					-- the last value of a client's Latest event has no Refresh: its datagram must not be a lost one
					MockNet.SetConditions(sim._MockNet, { Latency = 0.05, Jitter = 0.1, Loss = 0 })
				end
				for i, player in players do
					local l = ledger[player]
					local client = sim.As(player)
					if (frame + i) % 2 == 0 then -- 30/s each way, inside the Default rate (60/s)
						l.UpSent += 1
						client.Up.Fire({ seq = l.UpSent, note = "u" .. l.UpSent % 1000 })
						l.DownSent += 1
						server.Down.Fire(player, { seq = l.DownSent, hp = l.DownSent % 101 })
					end
					if (frame + i) % 3 == 0 then
						l.TapSent += 1
						client.Tap.Fire(l.TapSent)
					end
					l.BlipSent += 1
					server.Blip.Fire(player, l.BlipSent)
					server.Pos.Fire(player, { id = frame % 4, seq = frame })
					client.Aim.Fire(frame)
					if (frame + 7 * i) % 30 == 0 then -- 2 calls per second each
						l.Calls += 1
						sim.Spawn(function()
							local reply = client.Echo.Try(frame)
							if reply.Ok and reply.Value == frame * 3 then
								l.CallsOk += 1
							end
						end)
					end
					if (frame + 11 * i) % 90 == 0 then
						l.Asks += 1
						sim.Spawn(function()
							local reply = server.Ask.Try(player, frame)
							if reply.Ok and reply.Value == frame + 1 then
								l.AsksOk += 1
							end
						end)
					end
				end
				if frame % 4 == 0 then
					smallSent += 1
					server.Small.FireAll(smallSent)
				end
				if frame % 10 == 0 then
					bigSent += 1
					server.Big.FireAll({ seq = bigSent, blob = blob })
				end
				if frame % 15 == 0 then
					teamSent += 1
					server.Team.FireGroup(team, teamSent)
				end
				if frame % 20 == 0 then
					scoreSet = frame
					server.Score.Set(scoreSet)
				end
				sim.Run(1 / FPS)
				if frame % 600 == 0 then
					-- the per-player "seen" sets are bookkeeping, not engine state: keep them bounded
					for _, l in ledger do
						table.clear(l.BlipSeen)
						table.clear(l.TapSeen)
					end
				end
				if frame == WARMUP then
					-- a quiet second so nothing is in flight, then count what the engine and the network hold
					sim.Run(1)
					censusAfterWarmup = Kit.Census(roots)
					for _, player in players do
						memoryAfterWarmup[player] = sim.ServerNet.Server.StatsFor(player).MemoryBytes
					end
				end
			end
			-- let the last records, replies and calls land
			sim.Run(3)

			for _, player in players do
				local l = ledger[player]
				-- reliable: exact counts, exact order, no duplicate
				expect(l.OutOfOrder).toBe(0)
				expect(l.UpGot).toBe(l.UpSent)
				expect(l.DownGot).toBe(l.DownSent)
				expect(l.SmallGot).toBe(smallSent)
				expect(l.BigGot).toBe(bigSent)
				expect(l.TeamGot).toBe(if player == bob then 0 else teamSent)
				expect(l.CallsOk).toBe(l.Calls)
				expect(l.AsksOk).toBe(l.Asks)
				expect(sim.As(player).Score.Get()).toBe(scoreSet)
				-- unreliable: about 2 % lost per datagram, never more than sent
				expect(l.BlipGot <= l.BlipSent).toBe(true)
				expect(l.BlipGot >= l.BlipSent * 0.9).toBe(true)
				expect(l.TapGot <= l.TapSent).toBe(true)
				expect(l.TapGot >= l.TapSent * 0.9).toBe(true)
				expect(l.AimLast).toBe(SECONDS * FPS)
				-- no honest strike, nothing left in any queue
				expect(#sim.Violations(player)).toBe(0)
				local stats = sim.ServerNet.Server.StatsFor(player)
				expect(stats.Score).toBe(0)
				expect(stats.Queues).toEqual({
					Startup = 0,
					Hold = 0,
					PreListener = 0,
					Iter = 0,
					BacklogBytes = 0,
					InboundBacklog = 0,
				})
				expect(stats.RpcInFlight).toBe(0)
				expect(stats.Zombies).toBe(0)
				expect(stats.Rekeys).toBe(0)
				expect(stats.MemoryBytes <= memoryAfterWarmup[player]).toBe(true)
			end
			-- the server's books agree with the clients'
			local definitions = sim.Stats().Definitions
			local upSent = ledger[alice].UpSent + ledger[bob].UpSent + ledger[carol].UpSent
			expect(definitions["Arena.Up"].Received).toBe(upSent)
			local calls = ledger[alice].Calls + ledger[bob].Calls + ledger[carol].Calls
			expect(definitions["Arena.Echo"].Rpc.Ok).toBe(calls)
			expect(definitions["Arena.Echo"].Rpc.Timeout).toBe(0)
			local security = sim.Stats().Security
			expect(security.Replays).toBe(0)
			expect(security.MacFailures.R).toBe(0)
			expect(security.InboundLost).toBe(0)
			expect(security.RehandshakeDropped).toBe(0)

			-- Extend the run to distinguish bounded queues from growth with total traffic.
			local census = Kit.Census(roots)
			expect(census.Entries <= censusAfterWarmup.Entries + 256).toBe(true)
			expect(census.Tables <= censusAfterWarmup.Tables + 32).toBe(true)
			expect(census.BufferBytes <= censusAfterWarmup.BufferBytes + 16384).toBe(true)
		end)
	end)
end
