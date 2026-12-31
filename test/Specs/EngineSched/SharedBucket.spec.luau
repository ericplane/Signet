--!nonstrict
-- Players who receive only broadcasts can share a bucket. Compare every balance, the
-- median, the majority in credit and the loading flag against a model that visits each
-- player.
local RS = game:GetService("ReplicatedStorage")
local Jest = require(RS.DevPackages.JestGlobals)
local Test = require(RS.DevPackages.SignetTest)
local Net = require(RS.Packages.Signet)
local Budget = require(RS.Packages.Signet.Sched.Budget)
local Bucket = require(RS.Packages.Signet.Gate.Bucket)
local Caps = require(RS.Packages.Signet.Core.Defaults).Caps
local describe, it, expect = Jest.describe, Jest.it, Jest.expect

local FIELDS = { "Tokens", "Last", "Rate", "Cap", "Floor", "Credit", "Spilled" }

local Model = {}

function Model.Refresh(s, rate, burst, now)
	if s.Rate ~= rate or s.Burst ~= burst then
		s.Rate, s.Burst = rate, burst
		Bucket.SetRate(s.Bucket, rate, burst, now)
		s.Bucket.Floor = -burst
		local reserve = math.max(Caps.UnicastReserveMin, Caps.UnicastReserveFraction * rate)
		Bucket.SetRate(s.Reserve, reserve, Caps.UnicastReserveBurst, now)
	end
end

function Model.Spend(s, bytes, now)
	local main = math.min(bytes, math.max(0, Bucket.Available(s.Bucket, now)))
	local reserve = math.min(bytes - main, math.max(0, Bucket.Available(s.Reserve, now)))
	for _, take in { { s.Bucket, main }, { s.Reserve, reserve }, { s.Bucket, bytes - main - reserve } } do
		if take[2] > 0 then
			Bucket.Debit(take[1], take[2], now)
		end
	end
end

local function isLoading(state)
	return state ~= "Est" and state ~= "Quarantined" and state ~= "Closed"
end

function Model.Broadcast(sessions, bytes, now)
	local loading = false
	for _, s in sessions do
		if s.State == "Est" then
			Bucket.Debit(s.Bucket, bytes, now)
		elseif isLoading(s.State) then
			loading = true
		end
	end
	return loading
end

function Model.Median(sessions, now)
	local list, positive = {}, 0
	for _, s in sessions do
		if s.State == "Est" then
			local tokens = Bucket.Available(s.Bucket, now)
			table.insert(list, tokens)
			positive += if tokens > 0 then 1 else 0
		end
	end
	table.sort(list)
	return list[(#list + 1) // 2] or math.huge, #list == 0 or positive * 2 > #list
end

local function world(rate, burst)
	local clock = { T = 100 }
	local rt: any = {
		Sched = {},
		Sessions = {},
		PlayerStates = {},
		Members = {},
		Config = { Server = { OutboundBytesPerSecond = rate, OutboundBurst = burst } },
		Profile = { Mode = 0, TagBytes = 4 },
		Clock = {
			Now = function()
				return clock.T
			end,
		},
	}
	Budget.InitRuntime(rt)
	return rt, clock
end

-- Count players sharing the bucket and check the bookkeeping whenever the list is
-- current.
local function tidy(rt)
	local state = rt.Sched.Budget
	if state.Count < 0 then
		return 0, true
	end
	local est, sharing, apart, ok = 0, 0, {}, true
	for _, s in state.Apart do
		apart[s] = (apart[s] or 0) + 1
	end
	for _, s in rt.Sessions do
		local shares = s.Bucket == state.Shared
		est += if s.State == "Est" then 1 else 0
		sharing += if shares then 1 else 0
		if (s.State == "Est" and not shares) ~= (apart[s] == 1) or (shares and s.State ~= "Est") then
			ok = false
		end
	end
	return sharing, ok and state.Est == est and state.Count == est - sharing and #state.Apart == est - sharing
end

local STATES = { "Est", "Est", "Est", "Keyx", "Await", "Connecting", "Quarantined" }

-- The mood controls how often a player gets a private send.
local function play(seed, mood, steps)
	local rng = Random.new(seed)
	local function rnd(n)
		return rng:NextInteger(1, n)
	end
	local rates = { 1000, 1000, 1000, 3000.7, 777.3 }
	local bursts = { 2000, 2000, 2000, 5000, 900 }
	local rt, clock = world(rates[rnd(5)], bursts[rnd(5)])
	local server, model, own = rt.Config.Server, {}, {}
	local players, named = {}, 0
	local function enter()
		named += 1
		local player = `p{named}`
		local s = { Player = player, State = STATES[rnd(#STATES)] }
		rt.PlayerStates[player] = {}
		Budget.Init(rt, s)
		rt.Sessions[player], own[player] = s, s.Bucket
		local rate, burst = server.OutboundBytesPerSecond, server.OutboundBurst
		model[player] = {
			State = s.State,
			Rate = rate,
			Burst = burst,
			Bucket = table.clone(s.Bucket),
			Reserve = table.clone(s.Reserve),
		}
		table.insert(players, player)
	end
	for _ = 1, rnd(9) do
		enter()
	end
	local function rateOf(player)
		return rt.PlayerStates[player].BudgetOverride or server.OutboundBytesPerSecond
	end
	local seen = { Shared = 0, Mixed = 0, Reads = 0 }
	for step = 1, steps do
		local tick = rnd(8)
		if tick <= 5 then
			clock.T += 1 / 60
		elseif tick == 6 then
			clock.T += rng:NextNumber() * 4
		end
		-- A caller may still have an earlier time cached.
		local now = if rnd(20) == 1 then clock.T - 0.01 else clock.T
		local k = rnd(100)
		local player = players[rnd(math.max(1, #players))]
		local s, m = rt.Sessions[player], model[player]
		if k <= 60 then
			local bytes = if rnd(6) == 1 then rnd(4000) else rnd(40)
			expect(Budget.ChargeBroadcast(rt, bytes, now, true)).toBe(Model.Broadcast(model, bytes, now))
		elseif k <= 60 + mood and s ~= nil then
			local bytes = if rnd(5) == 1 then rnd(3000) else rnd(60)
			if rnd(2) == 1 then
				Budget.Charge(rt, s, bytes, now)
				Model.Spend(m, bytes, now)
			else
				Model.Refresh(m, rateOf(player), server.OutboundBurst, now)
				local main, reserve = Budget.FrameRoom(rt, s, bytes, now, if rnd(2) == 1 then bytes else nil)
				if main ~= nil then
					Budget.Spend(rt, s, bytes, main, reserve, now)
					Model.Spend(m, bytes, now)
				end
			end
		elseif k <= 92 or s == nil then
			continue
		elseif k <= 95 then
			s.State = STATES[rnd(#STATES)]
			m.State = s.State
			Budget.Moved(rt, s)
		elseif k == 96 and #players < 12 then
			enter()
		elseif k == 97 then
			s.State = "Closed"
			Budget.Moved(rt, s)
			rt.Sessions[player], model[player] = nil, nil
			table.remove(players, table.find(players, player))
			-- A departing session must keep only its own bucket.
			expect(s.Bucket).toBe(own[player])
		elseif k == 98 then
			local rate = rates[rnd(5)]
			Budget.SetBudget(rt, player, rate)
			Model.Refresh(m, rate, server.OutboundBurst, clock.T)
		-- Each player sees the new limits on the next visit.
		elseif k == 99 then
			server.OutboundBytesPerSecond, server.OutboundBurst = rates[rnd(5)], bursts[rnd(5)]
		else
			for name, session in rt.Sessions do
				Budget.Refresh(rt, session, now)
				Model.Refresh(model[name], rateOf(name), server.OutboundBurst, now)
			end
		end
		for name, session in rt.Sessions do
			local want = model[name]
			for _, field in FIELDS do
				if session.Bucket[field] ~= want.Bucket[field] then
					error(`seed {seed} step {step}: {name}.{field} {session.Bucket[field]}, not {want.Bucket[field]}`)
				end
			end
			if session.Reserve.Tokens ~= want.Reserve.Tokens then
				error(`seed {seed} step {step}: the reserve of {name}`)
			end
			if session.Bucket ~= rt.Sched.Budget.Shared and session.Bucket ~= own[name] then
				error(`seed {seed} step {step}: {name} has a new table`)
			end
		end
		local sharing, ok = tidy(rt)
		expect(ok).toBe(true)
		seen.Shared += if sharing > 1 then 1 else 0
		seen.Mixed += if sharing > 0 and rt.Sched.Budget.Count > 0 then 1 else 0
		-- These queries also visit the players, so skip them on some steps.
		if rnd(2) == 1 then
			local at = clock.T + rnd(3) / 100
			local median, majority = Model.Median(model, at)
			if rnd(2) == 1 then
				expect(Budget.MedianEstAvailable(rt, at)).toBe(median)
			else
				expect(Budget.MedianEstPositive(rt, at)).toBe(majority)
			end
			seen.Reads += 1
		end
	end
	return seen
end

describe("the shared bucket", function()
	for name, mood in { ["few private sends"] = 2, ["some private sends"] = 12, ["many private sends"] = 30 } do
		it(`is each player's own, to the last bit: {name}`, function()
			local shared, mixed = 0, 0
			for seed = 1, 40 do
				local seen = play(seed * 100 + mood, mood, 400)
				shared += seen.Shared
				mixed += seen.Mixed
			end
			expect(shared).toBeGreaterThan(500)
			expect(mixed).toBeGreaterThan(500)
		end)
	end

	local function crowd(n, edit)
		local rt, clock = world(1000, 2000)
		for i = 1, n do
			local s = { State = "Est" }
			rt.Sessions[i], rt.PlayerStates[i] = s, {}
			Budget.Init(rt, s)
			if edit ~= nil then
				edit(rt, i, s)
			end
		end
		return rt,
			function(count)
				for _ = 1, count do
					clock.T += 1 / 60
					Budget.ChargeBroadcast(rt, 10, clock.T)
				end
				return rt.Sched.Budget.Count
			end,
			clock
	end

	it("holds everyone from the first broadcast on, and takes a player back a moment after a private send", function()
		local rt, broadcast, clock = crowd(40)
		expect(broadcast(1)).toBe(0)
		Budget.Charge(rt, rt.Sessions[7], 100, clock.T)
		expect(rt.Sched.Budget.Count).toBe(1)
		expect(broadcast(1)).toBe(1) -- private bucket still below capacity
		expect(broadcast(40)).toBe(0)
	end)

	it("starts with the players on the configured rate, whoever has one of their own", function()
		local _, broadcast = crowd(12, function(rt, i)
			if i % 3 == 1 then
				Budget.SetBudget(rt, i, 500 + i)
			end
		end)
		expect(broadcast(1)).toBe(4)
	end)

	it("holds players who all have the same budget of their own", function()
		local _, broadcast = crowd(12, function(rt, i)
			Budget.SetBudget(rt, i, 5000)
		end)
		expect(broadcast(1)).toBe(0)
	end)

	it("starts anew with full players once the last one has left it", function()
		local rt, broadcast, clock = crowd(5)
		broadcast(1)
		for i = 1, 5 do
			Budget.Charge(rt, rt.Sessions[i], if i == 1 then 1900 else 20, clock.T)
		end
		expect(rt.Sched.Budget.Count).toBe(5)
		-- Only the player in debt stays outside the shared bucket.
		expect(broadcast(33)).toBe(1)
	end)

	for _, field in { "Tokens", "Last", "Rate", "Cap", "Floor" } do
		it(`keeps a player apart whose {field} differs`, function()
			local rt, broadcast = crowd(3)
			broadcast(1)
			local s = rt.Sessions[2]
			Budget.Charge(rt, s, 1, 200)
			local state = rt.Sched.Budget
			for _, name in FIELDS do
				s.Bucket[name] = state.Shared[name]
			end
			s.Bucket[field] -= 1 / 1024
			state.Round = 0
			-- An earlier timestamp must refill neither bucket.
			Budget.ChargeBroadcast(rt, 1, 50)
			expect({ state.Count, s.Bucket ~= state.Shared }).toEqual({ 1, true })
			s.Bucket[field] += 1 / 1024
			state.Round = 0
			Budget.ChargeBroadcast(rt, 1, 50)
			expect(state.Count).toBe(0)
		end)
	end

	it("answers who was loading before the warning's listeners ran", function()
		local rt, _, clock = crowd(2)
		local state, tell = rt.Sched.Budget, Budget.Tell
		state.WindowStart, state.WindowBytes = 1, 1e9
		local inner
		Budget.Tell = function()
			local s = { State = "Await" }
			rt.Sessions[3], rt.PlayerStates[3] = s, {}
			Budget.Init(rt, s)
			inner = Budget.ChargeBroadcast(rt, 5, clock.T, true)
		end
		local ok, outer = pcall(Budget.ChargeBroadcast, rt, 10, clock.T)
		Budget.Tell = tell
		expect({ ok, outer, inner }).toEqual({ true, false, true })
		expect(rt.Sessions[1].Bucket.Tokens).toBe(2000 - 15)
	end)

	it("walks everyone again after a round that was cut off while they joined", function()
		local rt, broadcast, clock = crowd(3)
		Budget.MedianEstAvailable(rt, clock.T)
		local state = rt.Sched.Budget
		local second, third = state.Apart[2], state.Apart[3]
		local bucket = second.Bucket
		second.Bucket = nil
		setmetatable(second, {
			__index = function(_, key)
				if key == "Bucket" then
					assert(third.Bucket ~= state.Shared, "cut off")
					return bucket
				end
				return nil
			end,
		})
		local ok, why = pcall(broadcast, 1)
		setmetatable(second, nil)
		second.Bucket = bucket
		expect({ ok, string.find(why, "cut off", 1, true) ~= nil }).toEqual({ false, true })
		expect(Budget.MedianEstAvailable(rt, clock.T)).toBe(2000 - 10)
		expect({ broadcast(1), #state.Apart }).toEqual({ 0, 0 })
		expect(select(2, tidy(rt))).toBe(true)
	end)

	it("counts a player whose clock failed while they were let in", function()
		local rt, broadcast, clock = crowd(2)
		broadcast(1)
		rt.Sessions[3], rt.PlayerStates[3] = { State = "Await" }, {}
		local now = rt.Clock.Now
		rt.Clock.Now = function()
			error("no time")
		end
		expect((pcall(Budget.Init, rt, rt.Sessions[3]))).toBe(false)
		rt.Clock.Now = now
		expect(Budget.ChargeBroadcast(rt, 10, clock.T)).toBe(true) -- a player is still loading
	end)

	it("lets go of a player who left at once", function()
		local rt, broadcast = crowd(3)
		broadcast(1)
		local s = rt.Sessions[2]
		Budget.Charge(rt, s, 100, 100)
		s.State = "Closed"
		Budget.Moved(rt, s)
		rt.Sessions[2] = nil
		expect(#rt.Sched.Budget.Apart).toBe(0)
		local left = s.Bucket.Tokens
		broadcast(3)
		expect(s.Bucket.Tokens).toBe(left)
	end)
end)

-- Check each simulated server charge against the balances immediately before it.
local function watch(rt)
	local real =
		{ Charge = Budget.ChargeBroadcast, Median = Budget.MedianEstAvailable, Most = Budget.MedianEstPositive }
	local seen = { Charges = 0, Shared = 0, Wrong = {} }
	local function check(what, ok)
		if not ok then
			table.insert(seen.Wrong, what)
		end
	end
	local function copies()
		local list = {}
		for player, s in rt.Sessions do
			list[player] = { State = s.State, Bucket = table.clone(s.Bucket) }
		end
		return list
	end
	Budget.ChargeBroadcast = function(on, bytes, now, hold)
		if on ~= rt then
			return real.Charge(on, bytes, now, hold)
		end
		local before = copies()
		local want = Model.Broadcast(before, bytes, now)
		local got = real.Charge(on, bytes, now, true)
		seen.Charges += 1
		local sharing, ok = tidy(rt)
		seen.Shared += if sharing > 1 then 1 else 0
		check("list", ok)
		check("loading", got == want)
		for player, s in rt.Sessions do
			for _, field in FIELDS do
				check(field, s.Bucket[field] == before[player].Bucket[field])
			end
		end
		if not hold then
			Budget.Tell(rt)
		end
		return got
	end
	Budget.MedianEstAvailable = function(on, now)
		local got = real.Median(on, now)
		check("median", on ~= rt or got == Model.Median(copies(), now))
		return got
	end
	Budget.MedianEstPositive = function(on, now)
		local got = real.Most(on, now)
		check("majority", on ~= rt or got == select(2, Model.Median(copies(), now)))
		return got
	end
	return seen,
		function()
			Budget.ChargeBroadcast, Budget.MedianEstAvailable, Budget.MedianEstPositive =
				real.Charge, real.Median, real.Most
		end
end

describe("the shared bucket on a server", function()
	for _, mode in { "Off", "Integrity" } do
		it(`follows joins, leaves, quarantine, release and new handshakes ({mode})`, function()
			local bundle = Net.Define(`SharedBucket{mode}`, {
				All = Net.ToClient(Net.T.U16, { Broadcast = "Always" }),
				Puff = Net.ToClient(Net.T.U16, { Delivery = "Unreliable" }),
				Big = Net.ToClient(Net.T.Buffer(20000)),
				Own = Net.ToClient(Net.T.U16),
			}, { Audience = "Everyone" })
			local sim = Test.Loopback(bundle, { Mode = mode, Players = 5, Seed = 11, Conditions = { Latency = 0.05 } })
			sim.Step(60)
			local rt = sim._ServerRuntime
			local Server = require(RS.Packages.Signet.Session.Server)
			local rng = Random.new(5)
			local seen, done = watch(rt)
			local conn = Net.OnLog(function(record)
				-- Simulate game code sending from a log listener during the flush.
				if record.Code == "BROADCAST_OVER_BUDGET" then
					sim.Server.Own.Fire(sim.Players[1], 1)
					sim.ServerNet.Server.SetBudget(sim.Players[2], 9000)
					sim.ServerNet.Flush()
				end
			end)
			local ok, err = pcall(function()
				for i = 1, 600 do
					sim.Server.All.FireAll(i)
					if i % 2 == 0 then
						sim.Server.Puff.FireAll(i)
					end
					if i % 97 == 0 then
						sim.Server.Big.FireAll(buffer.create(18000))
					end
					local player = sim.Players[rng:NextInteger(1, #sim.Players)]
					local session = rt.Sessions[player]
					if rng:NextInteger(1, 25) == 1 then
						sim.Server.Own.Fire(player, i)
					end
					if i % 40 == 0 and session ~= nil then
						Server.Quarantine(rt, session)
					elseif i % 40 == 15 then
						for _, other in rt.Sessions do
							Server.Unquarantine(rt, other)
						end
					elseif i % 90 == 25 then
						sim.AddPlayer()
					elseif i % 90 == 70 then
						sim.RemovePlayer(player)
					elseif i % 70 == 30 and session ~= nil and session.State == "Est" then
						Server.Rehello(rt, session, 1)
					elseif i == 300 then
						local budget = rt.Sched.Budget
						budget.WindowStart, budget.WindowBytes, budget.WarnedAt = rt.FrameNow - 6, 1e9, -math.huge
					end
					sim.Step(1)
				end
			end)
			conn:Disconnect()
			done()
			expect({ ok, err }).toEqual({ true })
			expect(seen.Wrong).toEqual({})
			expect(seen.Charges).toBeGreaterThan(250)
			expect(seen.Shared).toBeGreaterThan(100)
			sim.Destroy()
		end)
	end
end)
