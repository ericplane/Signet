--!nonstrict
-- The benchmark isolates server work for state updates at benchmark and game sizes,
-- with warm and cold starts.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local EVICT_BYTES = 16 * 1024 * 1024

local RELAX = {
	Server = {
		OutboundBytesPerSecond = 8388608,
		OutboundBurst = 16777216,
		BacklogSoft = 8388608,
		BacklogHard = 33554432,
		MemoryCeiling = 67108864,
	},
}

local function lcg(seed: number): () -> number
	local x = seed
	return function(): number
		x = (x * 1103515245 + 12345) % 2147483648
		return x / 2147483648
	end
end

local function trimmed(list: { number }, n: number): number
	local s = table.move(list, 1, n, 1, table.create(n))
	table.sort(s)
	local from, to = n // 10 + 1, n - n // 10
	local sum = 0
	for i = from, to do
		sum += s[i]
	end
	return sum / (to - from + 1)
end

return {
	Name = "State sync study (bench + game sizes, server-isolated)",
	Setup = function(require, _mode)
		local Pkg = ReplicatedStorage.Packages.Signet
		local Net = require(Pkg)
		local SignetTest = require(ReplicatedStorage.DevPackages.SignetTest)
		local Flush = require(Pkg.Sched.Flush)
		local Delta = require(Pkg.Codec.Delta)
		local Evict = require(ReplicatedStorage.SignetDev.Test.Helpers.Benchmarks.Evict)
		local t = Net.T

		local samples = table.create(2048, 0)
		local function measure(n: number, cold: boolean, fn: (i: number) -> (), between: (() -> ())?): number
			for i = 1, n do
				if cold then
					Evict.Sweep(EVICT_BYTES)
				end
				local t0 = os.clock()
				fn(i)
				samples[i] = os.clock() - t0
				if between then
					between()
				end
			end
			return trimmed(samples, n) * n
		end

		local function makeKeyed(name: string, nRecs: number, nPlayers: number, withString: boolean)
			local schema = if withString
				then t.Struct({ count = t.U16, level = t.U8, equipped = t.Bool, name = t.String(16) })
				else t.Struct({ count = t.U16, level = t.U8, equipped = t.Bool })
			local bundle = Net.Define(name, {
				Records = Net.Value(t.Map(t.U16, schema, math.max(4096, nRecs + 512)), { Delta = true }),
			}, { Audience = "Everyone" })
			local sim = SignetTest.Loopback(bundle, { Players = nPlayers, Seed = 7, Config = RELAX })
			local S = sim.Server
			local srt = sim._ServerRuntime
			-- S12 overrides the map for players outside its area. Keep the group empty
			-- so everyone here sees the map.
			local away = sim.ServerNet.Group(`Away_{name}`)
			S.Records.SetForGroup(away, {})
			sim.Step(5)
			local rand = lcg(42)
			local recs: { [number]: any } = {}
			for id = 1, nRecs do
				recs[id] = if withString
					then {
						count = math.floor(rand() * 1000),
						level = 1 + math.floor(rand() * 99),
						equipped = rand() < 0.2,
						name = `item_{id}`,
					}
					else {
						count = math.floor(rand() * 1000),
						level = 1 + math.floor(rand() * 99),
						equipped = rand() < 0.2,
					}
			end
			local orig = table.clone(recs)
			S.Records.Set(recs)
			sim.Step(4)
			srt.Transport.FireClient = function() end
			srt.Transport.FireAllClients = function() end
			local ms = srt.DefinesByName[name].Members[1]
			local k = 0
			local rmCur, insCur = 1, nRecs + 1
			local function nextPatch(mutateKeys: boolean?): ({ [number]: any }, { number }?)
				k += 1
				local p = {}
				local got = 0
				local step = 0
				while got < 20 do
					step += 1
					local id = ((k * 37 + step * 97) % nRecs) + 1
					if p[id] == nil and recs[id] ~= nil then
						local old = recs[id]
						local r = if withString
							then {
								count = (old.count + 1) % 65536,
								level = old.level,
								equipped = old.equipped,
								name = old.name,
							}
							else { count = (old.count + 1) % 65536, level = old.level, equipped = old.equipped }
						recs[id] = r
						p[id] = r
						got += 1
					end
				end
				if not mutateKeys then
					return p, nil
				end
				while recs[rmCur] == nil or p[rmCur] ~= nil do
					rmCur = rmCur % nRecs + 1
				end
				local rm = { rmCur }
				recs[rmCur] = nil
				local insId = insCur
				insCur += 1
				local nr = if withString
					then { count = 1, level = 1, equipped = false, name = `new_{insId}` }
					else { count = 1, level = 1, equipped = false }
				recs[insId] = nr
				p[insId] = nr
				return p, rm
			end
			-- Initialise the Place table before timing.
			S.Records.Patch(nextPatch(false))
			Flush.Heartbeat(srt, 1 / 60)
			return {
				Sim = sim,
				S = S,
				Srt = srt,
				Ms = ms,
				Recs = recs,
				NextPatch = nextPatch,
				-- Reset the map and patch schedule so each sample swaps keys from the
				-- same starting state.
				Reset = function()
					recs = table.clone(orig)
					k, rmCur, insCur = 0, 1, nRecs + 1
					S.Records.Set(table.clone(orig))
					Flush.Heartbeat(srt, 1 / 60)
					S.Records.Patch(nextPatch(false))
					Flush.Heartbeat(srt, 1 / 60)
				end,
				Flush = function()
					Flush.Heartbeat(srt, 1 / 60)
				end,
			}
		end

		local bundles: { [string]: any } = {}
		local function makeCrowd(name: string, nEntities: number, nPlayers: number, shipped: boolean)
			local bundle = bundles[name]
				or Net.Define(name, {
					Crowd = Net.ToClient(
						t.Struct({ id = t.U16, seq = t.U16, pos = t.Vector3(), yaw = t.Angle }),
						{ Delivery = "Latest", LatestKey = "id" }
					),
				}, { Audience = "Everyone" })
			bundles[name] = bundle
			local sim =
				SignetTest.Loopback(bundle, { Players = nPlayers, Seed = 7, Config = if shipped then nil else RELAX })
			local S = sim.Server
			local srt = sim._ServerRuntime
			sim.Step(5)
			srt.Transport.FireClient = function() end
			srt.Transport.FireAllClients = function() end
			local tClock = srt.Clock.Now()
			srt.Clock.Now = function()
				return tClock
			end
			local rand = lcg(77)
			local crowd = table.create(nEntities)
			for id = 1, nEntities do
				crowd[id] = { id = id, seq = 0, pos = Vector3.new(rand() * 500, rand() * 50, rand() * 500), yaw = 0 }
			end
			local tick = 0
			local function move()
				tick += 1
				for id = 1, nEntities do
					local e = crowd[id]
					e.seq = tick % 65536
					e.pos += Vector3.new(0.25, 0, 0.125)
					e.yaw = (tick * 0.05 + id) % 6 - 3
				end
			end
			local function flush()
				tClock += 1 / 60
				Flush.Heartbeat(srt, 1 / 60)
			end
			for _ = 1, 15 do
				move()
				S.Crowd.FireAllEach(crowd)
				flush()
				flush()
			end
			return { Sim = sim, S = S, Srt = srt, Crowd = crowd, Move = move, Flush = flush }
		end

		-- Use 100 plain values for 40 players to represent a game.
		local function makeValues()
			local fields = {}
			for i = 1, 100 do
				fields[`V{i}`] = Net.Value(if i % 2 == 0 then t.U32 else t.Struct({ phase = t.U8, left = t.U16 }))
			end
			local bundle = Net.Define("SS_Values", fields, { Audience = "Everyone" })
			local sim = SignetTest.Loopback(bundle, { Players = 40, Seed = 7, Config = RELAX })
			local srt = sim._ServerRuntime
			sim.Step(5)
			srt.Transport.FireClient = function() end
			srt.Transport.FireAllClients = function() end
			local faces, tick = {}, 0
			for i = 1, 100 do
				faces[i] = sim.Server[`V{i}`]
			end
			return {
				Players = sim.Players,
				Faces = faces,
				Change = function(count: number)
					tick += 1
					for i = 1, count do
						faces[i].Set(if i % 2 == 0 then tick else { phase = tick % 200, left = tick % 60000 })
					end
				end,
				Flush = function()
					Flush.Heartbeat(srt, 1 / 60)
				end,
			}
		end

		-- Build only the requested cases to avoid allocating the other setups.
		local cache: { [string]: any } = {}
		local function get(key: string, fn: () -> any): any
			local v = cache[key]
			if v == nil then
				v = fn()
				cache[key] = v
			end
			return v
		end

		return {
			Measure = measure,
			Delta = Delta,
			K2000 = function()
				return get("K2000", function()
					return makeKeyed("SS_K2000", 2000, 1, false)
				end)
			end,
			K10kStr = function()
				return get("K10kStr", function()
					return makeKeyed("SS_K10kStr", 10000, 1, true)
				end)
			end,
			K10kMut = function()
				return get("K10kMut", function()
					return makeKeyed("SS_K10kMut", 10000, 1, false)
				end)
			end,
			K2000P50 = function()
				return get("K2000P50", function()
					return makeKeyed("SS_K2000P50", 2000, 50, false)
				end)
			end,
			K2000P50One = function()
				return get("K2000P50One", function()
					local k = makeKeyed("SS_K2000P50One", 2000, 50, false)
					for player in k.Srt.Sessions do
						k.P1 = player -- last session visited in every run
					end
					k.S.Records.SetFor(k.P1, table.clone(k.Recs))
					k.Flush()
					return k
				end)
			end,
			Values = function()
				return get("Values", makeValues)
			end,
			C150 = function()
				return get("C150", function()
					return makeCrowd("SS_C150", 150, 1, false)
				end)
			end,
			C500P50 = function()
				return get("C500P50", function()
					return makeCrowd("SS_C500P50", 500, 50, false)
				end)
			end,
			-- Give each sample a fresh crowd, buckets and clock so every run measures
			-- the same history.
			C500Ship = function()
				local old = cache.C500Ship
				if old ~= nil then
					old.Sim.Destroy()
				end
				local c = makeCrowd("SS_C500Ship", 500, 10, true)
				cache.C500Ship = c
				return c
			end,
			CUnicast = function()
				return get("CUnicast", function()
					local c = makeCrowd("SS_CUni", 150, 10, false)
					c.P1 = c.Sim.Players[1]
					c.Grp = c.Sim.ServerNet.Group("SS_CUniGrp")
					for i = 1, 5 do
						c.Grp:Add(c.Sim.Players[i])
					end
					return c
				end)
			end,
		}
	end,
	Cases = {
		{
			Name = "Keyed N=2000 P=1 (away): Patch warm",
			Run = function(st, n)
				local k = st.K2000()
				local p = k.NextPatch(false)
				return st.Measure(n, false, function()
					k.S.Records.Patch(p)
				end, function()
					k.Flush()
					p = k.NextPatch(false)
				end)
			end,
		},
		{
			Name = "Keyed N=2000 P=1 (away): Patch cold",
			Run = function(st, n)
				local k = st.K2000()
				local p = k.NextPatch(false)
				return st.Measure(n, true, function()
					k.S.Records.Patch(p)
				end, function()
					k.Flush()
					p = k.NextPatch(false)
				end)
			end,
		},
		{
			Name = "Keyed N=2000 P=1 (away): Flush warm",
			Run = function(st, n)
				local k = st.K2000()
				k.S.Records.Patch(k.NextPatch(false))
				return st.Measure(n, false, function()
					k.Flush()
				end, function()
					k.S.Records.Patch(k.NextPatch(false))
				end)
			end,
		},
		{
			Name = "Keyed N=2000 P=1: JoinNoop Patch(all)",
			Run = function(st, n)
				local k = st.K2000()
				local all = table.clone(k.Recs)
				return st.Measure(n, false, function()
					k.S.Records.Patch(all)
				end)
			end,
		},
		{
			Name = "Keyed N=2000: Keyframe Delta.Encode",
			Run = function(st, n)
				local k = st.K2000()
				local plan = k.Ms.Value._Delta
				local img = k.Ms.Value._Main.Img
				return st.Measure(n, false, function()
					st.Delta.Encode(plan, nil, img)
				end)
			end,
		},
		{
			Name = "Keyed N=10000 +String P=1: Patch warm",
			Run = function(st, n)
				local k = st.K10kStr()
				local p = k.NextPatch(false)
				return st.Measure(n, false, function()
					k.S.Records.Patch(p)
				end, function()
					k.Flush()
					p = k.NextPatch(false)
				end)
			end,
		},
		{
			Name = "Keyed N=10000 +String P=1: Patch cold",
			Run = function(st, n)
				local k = st.K10kStr()
				local p = k.NextPatch(false)
				return st.Measure(n, true, function()
					k.S.Records.Patch(p)
				end, function()
					k.Flush()
					p = k.NextPatch(false)
				end)
			end,
		},
		{
			Name = "Keyed N=10000 +1rm/1ins P=1: Patch warm",
			Run = function(st, n)
				local k = st.K10kMut()
				k.Reset()
				local p, rm = k.NextPatch(true)
				return st.Measure(n, false, function()
					k.S.Records.Patch(p, rm)
				end, function()
					k.Flush()
					p, rm = k.NextPatch(true)
				end)
			end,
		},
		{
			Name = "Keyed N=2000 P=50 (away): Patch warm",
			Run = function(st, n)
				local k = st.K2000P50()
				local p = k.NextPatch(false)
				return st.Measure(n, false, function()
					k.S.Records.Patch(p)
				end, function()
					k.Flush()
					p = k.NextPatch(false)
				end)
			end,
		},
		{
			Name = "Keyed N=2000 P=50 (away): Flush warm",
			Run = function(st, n)
				local k = st.K2000P50()
				k.S.Records.Patch(k.NextPatch(false))
				return st.Measure(n, false, function()
					k.Flush()
				end, function()
					k.S.Records.Patch(k.NextPatch(false))
				end)
			end,
		},
		{
			Name = "Keyed N=2000 P=50: 1-of-50 (last visited) PatchFor Flush",
			Run = function(st, n)
				local k = st.K2000P50One()
				k.S.Records.PatchFor(k.P1, k.NextPatch(false))
				return st.Measure(n, false, function()
					k.Flush()
				end, function()
					k.S.Records.PatchFor(k.P1, k.NextPatch(false))
				end)
			end,
		},
		{
			Name = "Values V=100 P=40: 3 change, Flush warm",
			Run = function(st, n)
				local v = st.Values()
				v.Change(3)
				return st.Measure(n, false, v.Flush, function()
					v.Change(3)
				end)
			end,
		},
		{
			Name = "Values V=100 P=40: 20 change, Flush warm",
			Run = function(st, n)
				local v = st.Values()
				v.Change(20)
				return st.Measure(n, false, v.Flush, function()
					v.Change(20)
				end)
			end,
		},
		{
			Name = "Values V=100 P=40: Set x20 warm",
			Run = function(st, n)
				local v = st.Values()
				return st.Measure(n, false, function()
					v.Change(20)
				end, v.Flush)
			end,
		},
		{
			Name = "Values V=100 P=40: SetFor each + Flush warm",
			Run = function(st, n)
				local v = st.Values()
				local set, players = v.Faces[100].SetFor, v.Players
				return st.Measure(n, false, function(i)
					for at, player in players do
						set(player, 1000 * i + at)
					end
					v.Flush()
				end)
			end,
		},
		{
			Name = "Crowd E=150 P=1 relax: FireAllEach warm",
			Run = function(st, n)
				local c = st.C150()
				return st.Measure(n, false, function()
					c.S.Crowd.FireAllEach(c.Crowd)
				end, function()
					c.Flush()
					c.Flush()
					c.Move()
				end)
			end,
		},
		{
			Name = "Crowd E=150 P=1 relax: FireAllEach cold",
			Run = function(st, n)
				local c = st.C150()
				return st.Measure(n, true, function()
					c.S.Crowd.FireAllEach(c.Crowd)
				end, function()
					c.Flush()
					c.Flush()
					c.Move()
				end)
			end,
		},
		{
			Name = "Crowd E=150 P=1 relax: Flush warm",
			Run = function(st, n)
				local c = st.C150()
				c.S.Crowd.FireAllEach(c.Crowd)
				return st.Measure(n, false, function()
					c.Flush()
				end, function()
					c.Flush()
					c.Move()
					c.S.Crowd.FireAllEach(c.Crowd)
				end)
			end,
		},
		{
			Name = "Crowd E=500 P=50 relax: FireAllEach warm",
			Run = function(st, n)
				local c = st.C500P50()
				return st.Measure(n, false, function()
					c.S.Crowd.FireAllEach(c.Crowd)
				end, function()
					c.Flush()
					c.Flush()
					c.Move()
				end)
			end,
		},
		{
			Name = "Crowd E=500 P=50 relax: Flush warm",
			Run = function(st, n)
				local c = st.C500P50()
				c.S.Crowd.FireAllEach(c.Crowd)
				return st.Measure(n, false, function()
					c.Flush()
				end, function()
					c.Flush()
					c.Move()
					c.S.Crowd.FireAllEach(c.Crowd)
				end)
			end,
		},
		{
			Name = "Crowd E=500 P=10 shipped 32KB: Flush warm",
			Run = function(st, n)
				local c = st.C500Ship()
				c.S.Crowd.FireAllEach(c.Crowd)
				return st.Measure(n, false, function()
					c.Flush()
				end, function()
					c.Flush()
					c.Move()
					c.S.Crowd.FireAllEach(c.Crowd)
				end)
			end,
		},
		{
			Name = "Crowd E=150 Unicast Fire(p1) x150",
			Run = function(st, n)
				local c = st.CUnicast()
				local fire, p1, crowd = c.S.Crowd.Fire, c.P1, c.Crowd
				return st.Measure(n, false, function()
					for id = 1, 150 do
						fire(p1, crowd[id])
					end
				end, function()
					c.Flush()
					c.Move()
				end)
			end,
		},
		{
			Name = "Crowd E=150 FireGroup(5) x150",
			Run = function(st, n)
				local c = st.CUnicast()
				local fg, grp, crowd = c.S.Crowd.FireGroup, c.Grp, c.Crowd
				return st.Measure(n, false, function()
					for id = 1, 150 do
						fg(grp, crowd[id])
					end
				end, function()
					c.Flush()
					c.Move()
				end)
			end,
		},
	},
}
