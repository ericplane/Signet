--!nonstrict
-- The server cannot tell when a client learns of a revoke, so it silently charges late
-- records their event cost. A separate budget covers rate refusals, second Unordered
-- copies, cancels, answers and chunks before they owe tokens. Charged Unordered events,
-- requests and server calls pay for follow-ups. Refills cover early arrivals and
-- refusals after a long stall.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Buckets = require(script.Parent.Parent.Parent.Helpers.Buckets)
local Harness = require(script.Parent.Parent.Integration.Harness)
local Signet = ReplicatedStorage.Packages.Signet
local Frame = require(Signet.Security.Frame)
local Ids = require(Signet.Wire.Ids)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T
local track = Harness.Tracker()
afterEach(track.Cleanup)

local Open = Net.Define("RefusedRecordsOpen", {
	Chat = Net.ToServer(t.U8, { RateLimit = { PerSecond = 60, Burst = 120 } }),
	Slow = Net.ToServer(t.U8, { RateLimit = { PerSecond = 1, Burst = 1 } }),
	Big = Net.ToClient(t.Buffer(16000)),
	Race = Net.ToServer(t.U8, { Delivery = "Unordered", RateLimit = { PerSecond = 600, Burst = 1200 } }),
	Rare = Net.ToServer(t.U8, { Delivery = "Unordered", RateLimit = { PerSecond = 1, Burst = 1 } }),
})
local Asked = Net.Define("RefusedRecordsAsked", { Ask = Net.CallClient(t.U8, t.U8) })
local Burst = Net.Define("RefusedRecordsBurst", {
	Race = Net.ToServer(t.U8, { Delivery = "Unordered", RateLimit = { PerSecond = 100, Burst = 6000 } }),
})
local function cheap()
	return Net.ToServer(t.U8, {
		Delivery = "Unordered",
		Cost = 0.25,
		RateLimit = { PerSecond = 600, Burst = 1200 },
	})
end
local Busy = Net.Define("RefusedRecordsBusy", {
	One = cheap(),
	Two = cheap(),
	Three = cheap(),
	Four = cheap(),
	Blob = Net.ToServer(t.Buffer(4000)),
	Wait = Net.Call(t.U8, t.U8, { RateLimit = { PerSecond = 600, Burst = 1200 }, InFlight = 16 }),
	Ask = Net.CallClient(t.U8, t.U8),
})
local Shop = Net.Define("RefusedRecordsShop", {
	Buy = Net.ToServer(t.U8, { RateLimit = { PerSecond = 60, Burst = 120 } }),
	Look = Net.ToServer(t.U8, { Cost = 0.1, RateLimit = { PerSecond = 100, Burst = 100 } }),
	Peek = Net.ToServer(t.U8, { Delivery = "Unreliable", RateLimit = { PerSecond = 60, Burst = 120 } }),
	Rush = Net.ToServer(t.U8, { Delivery = "Unordered", RateLimit = { PerSecond = 600, Burst = 1200 } }),
}, { Audience = "Granted" })

local function setup(latency: number)
	local sim = track.Loopback(Open, {
		Defines = { Open, Shop },
		Mode = "Integrity",
		Players = 1,
		Manual = true,
		Seed = 6,
		Conditions = { Latency = latency },
	})
	local alice = sim.Players[1]
	Harness.StepUntil(sim, function()
		return Harness.Ready(sim, alice)
	end, 2400, "Ready")
	sim.ServerNet.Server.Grant(alice, "RefusedRecordsShop")
	Harness.StepUntil(sim, function()
		return Harness.Client(sim, alice).DefinesByName.RefusedRecordsShop.Acked
	end, 600, "granted")
	Harness.Frames(sim, math.ceil(latency * 60) + 2) -- allow the answer to arrive
	return sim, alice
end

-- Each frame carries 200 forged records.
local function flood(sim, player, path: string, frames: number)
	for _ = 1, frames do
		for _ = 1, 200 do
			sim.Forge(player, path, 1)
		end
		Harness.Frames(sim, 1)
	end
end

-- Repeat one record count times in a single frame on the chosen lane. A modified client
-- can seal that frame with its own keys.
local function inject(sim, player, lane: string, one: { number }, count: number)
	local client = Harness.Client(sim, player)
	local payload = buffer.create(#one * count)
	for i = 0, #one * count - 1 do
		buffer.writeu8(payload, i, one[i % #one + 1])
	end
	local profile = { Mode = client.Profile.Mode, TagBytes = client.Profile.TagBytes, Blake3 = client.Profile.Blake3 }
	local tx = if lane == "U" then client.Client.TxU else client.Client.TxR
	sim.Inject(player, lane, Frame.Seal(client.Crypto, tx, profile, lane == "U", 0, 0, payload, 0, #one * count))
end

-- The small bundles use 1-byte ids. An Unordered record follows the id with a u32
-- sequence number and the value 7.
local function unordered(sim, player, bundle, name: string, number: number): { number }
	local client = Harness.Client(sim, player)
	local member = Harness.Internal.BundleRecord(bundle).ByPath[name]
	local id = Ids.Encode(client.Client.IdsC2S, Harness.Internal.Runtime.Member(client, member).GlobalC2S)
	return { id, number % 256, number // 256, 0, 0, 7 }
end

-- Start with a half-full bucket and measure how many event tokens the action spends.
local function spent(sim, player, act: () -> ()): number
	local ps = Harness.PlayerState(sim, player)
	local events, now = Buckets(ps).Events, Harness.Server(sim).Clock.Now()
	local half = events.Cap / 2
	events.Tokens, events.Last = half, now
	act()
	return math.round(math.min(events.Cap, half + (events.Last - now) * events.Rate) - events.Tokens)
end

local function whole(ps): number
	return Buckets(ps).Events.Cap
		+ 4 * Buckets(ps).RFrames.Cap
		+ 10 * (Buckets(ps).Events.Rate + 4 * Buckets(ps).RFrames.Rate)
end

-- Hold reliable sends until the returned function releases them. With both set, hold
-- datagrams too.
local function hold(sim, player, both: boolean?): () -> ()
	local transport = Harness.Client(sim, player).Transport
	local fire, held = transport.FireServer, {}
	transport.FireServer = function(lane, ...)
		if lane == "R" or both then
			table.insert(held, table.pack(lane, ...))
		else
			fire(lane, ...)
		end
	end
	return function()
		transport.FireServer = fire
		for _, args in held do
			fire(table.unpack(args, 1, args.n))
		end
	end
end

describe("records the server does not take", function()
	it("earn an honest player nothing when a define is revoked, on a slow connection or behind a queue", function()
		for _, case in { { 0.03, 0 }, { 1.2, 0 }, { 0.05, 10 } } do
			local sim, alice = setup(case[1])
			local chats, sent, buys = 0, 0, 0
			sim.Server.Chat.On(function()
				chats += 1
			end)
			sim.ServerOf(Shop).Buy.On(function()
				buys += 1
			end)
			local buy, chat = sim.AsOf(Shop, alice).Buy.Fire, sim.As(alice).Chat.Fire
			local function play(frames: number)
				for _ = 1, frames do
					-- A client that knows about the revoke
					-- raises an error on this call.
					pcall(buy, 1)
					chat(1)
					sent += 1
					Harness.Frames(sim, 1)
				end
			end
			play(60)
			for _ = 1, case[2] do
				-- The large records delay REVOKE.
				sim.Server.Big.Fire(alice, buffer.create(15000))
			end
			sim.ServerNet.Server.Revoke(alice, "RefusedRecordsShop")
			play(480)
			Harness.Frames(sim, math.ceil(case[1] * 60) + 4)
			expect((pcall(buy, 1))).toBe(false)
			expect(sim.Violations(alice)).toEqual({})
			expect(chats).toBe(sent)
			-- On the slow connection the first request arrives after the revoke.
			expect(buys >= 30).toBe(case[1] < 1)
		end
	end)

	it("come out of the budget when a rate limit refuses them, and past it cost their sender events", function()
		local sim, alice = setup(0)
		local heard = 0
		sim.Server.Slow.On(function()
			heard += 1
		end)
		local ps = Harness.PlayerState(sim, alice)
		-- Start with 6,000 credits to shorten the run.
		ps.Uncharged, ps.UnchargedAt = 6000, Harness.Server(sim).Clock.Now()
		flood(sim, alice, "RefusedRecordsOpen.Slow", 20)
		-- Only the accepted events have spent tokens so far.
		expect(Buckets(ps).Events.Tokens > Buckets(ps).Events.Cap - 25).toBe(true)
		flood(sim, alice, "RefusedRecordsOpen.Slow", 220)
		local stats = sim.ServerNet.Stats()
		local walked = heard + stats.Definitions["RefusedRecordsOpen.Slow"].Dropped.Rate
		-- The flood sends 48,000 records in 4 s. The server can process the initial
		-- budget and burst, both refills and one extra frame on credit.
		expect(walked >= 6000 + Buckets(ps).Events.Cap).toBe(true)
		expect(
			walked
				<= 6000
					+ Buckets(ps).Events.Cap
					+ 4 * (2 * Buckets(ps).Events.Rate + 4 * Buckets(ps).RFrames.Rate)
					+ 256
		).toBe(true)
		expect(Buckets(ps).Events.Tokens < 1).toBe(true)
		expect(stats.Security.InboundDeferred > 0).toBe(true)
	end)

	it("come out of it at what their event costs", function()
		local sim, alice = setup(0)
		local ps = Harness.PlayerState(sim, alice)
		ps.Uncharged, ps.UnchargedAt = 1000, math.huge
		flood(sim, alice, "RefusedRecordsShop.Look", 8)
		local refused = sim.ServerNet.Stats().Definitions["RefusedRecordsShop.Look"].Dropped.Rate
		expect(refused > 500).toBe(true)
		expect(ps.Uncharged).toBeCloseTo(1000 - 0.1 * refused, 6)
	end)

	it("cost their sender an event token when the define was revoked, without a violation", function()
		local sim, alice = setup(0)
		sim.ServerNet.Server.Revoke(alice, "RefusedRecordsShop")
		local ps = Harness.PlayerState(sim, alice)
		expect(Buckets(ps).Events.Tokens > 1100).toBe(true)
		-- The member's RateLimit refuses most records.
		ps.Uncharged, ps.UnchargedAt = 0, math.huge
		flood(sim, alice, "RefusedRecordsShop.Buy", 60)
		expect(Buckets(ps).Events.Tokens < 1).toBe(true)
		expect(sim.ServerNet.Stats().Security.InboundDeferred > 0).toBe(true)
		expect(sim.Violations(alice)).toEqual({})
	end)

	it("cost their sender an event token when its client has not answered the grant, without a strike", function()
		local sim, alice = setup(0)
		local session = Harness.Session(sim, alice)
		session.Acks[session.SlotOf[Harness.Server(sim).DefinesByName.RefusedRecordsShop]] = nil
		local ps = Harness.PlayerState(sim, alice)
		ps.Uncharged, ps.UnchargedAt = 0, math.huge
		flood(sim, alice, "RefusedRecordsShop.Peek", 60)
		expect(Buckets(ps).Events.Tokens < 1).toBe(true)
		expect(sim.ServerNet.Server.Score(alice)).toBe(0)
	end)

	it("cost what the event costs, so the rest of an honest client's frame is within its budget", function()
		local sim = track.Loopback(Open, {
			Defines = { Open, Shop },
			Mode = "Integrity",
			Players = 1,
			Config = { Server = { Limits = { EventsBurst = 10 } } },
		})
		local alice = sim.Players[1]
		local heard = {}
		sim.Server.Chat.On(function(_, v)
			table.insert(heard, v)
		end)
		sim.ServerNet.Server.Grant(alice, "RefusedRecordsShop")
		sim.Run(0.1)
		Harness.MockNet.SetConditions(sim._MockNet, { Latency = 0.04 })
		sim.As(alice).Chat.Fire(1)
		sim.Run(0.1)
		for i = 1, 64 do
			sim.AsOf(Shop, alice).Look.Fire(i)
		end
		sim.As(alice).Chat.Fire(2)
		-- Leave the records in flight when the server revokes the define.
		Harness.Frames(sim, 1)
		sim.ServerNet.Server.Revoke(alice, "RefusedRecordsShop")
		sim.Run(1)
		expect(heard).toEqual({ 1, 2 })
		expect(sim.Violations(alice)).toEqual({})
	end)
end)

describe("records that cost no token of their own", function()
	it("an Unordered event costs one, whichever copy comes first, also while its define is revoked", function()
		local sim, alice = setup(0.2)
		local heard = 0
		sim.Server.Race.On(function()
			heard += 1
		end)
		expect(spent(sim, alice, function()
			for i = 1, 20 do
				sim.As(alice).Race.Fire(i)
				Harness.Frames(sim, 1)
			end
			sim.Run(1)
		end)).toBe(20)
		expect(heard).toBe(20)
		sim.ServerNet.Server.Revoke(alice, "RefusedRecordsShop")
		expect(spent(sim, alice, function()
			-- The client has yet to hear about the revoke.
			for i = 1, 10 do
				sim.AsOf(Shop, alice).Rush.Fire(i)
				Harness.Frames(sim, 1)
			end
			sim.Run(1)
		end)).toBe(10)
		expect(sim.Violations(alice)).toEqual({})
	end)

	it("a client that fires at its full rate stays within their budget through a stall of ten seconds", function()
		local sim, alice = setup(0.03)
		local release = hold(sim, alice)
		local ps = Harness.PlayerState(sim, alice)
		local least = math.huge
		local function frame()
			Harness.Frames(sim, 1)
			least = math.min(least, ps.Uncharged)
		end
		for _ = 1, 600 do
			-- Nine events a frame give 540 per second, the client's own refill rate.
			for i = 1, 9 do
				sim.As(alice).Race.Fire(i)
			end
			frame()
		end
		release()
		for _ = 1, 300 do
			frame()
		end
		expect(least > whole(ps) - 100).toBe(true)
		-- A dip below full proves that the budget counted the records.
		expect(least < whole(ps)).toBe(true)
		expect(sim.ServerNet.Server.Score(alice)).toBe(0)
	end)

	-- Start an unmodified client with a budget of 100 and suspend the timed refill.
	local function busy(limits)
		local sim = track.Loopback(Busy, {
			Mode = "Integrity",
			Players = 1,
			Manual = true,
			Config = { Server = { ClientFlush = "Timer", Limits = limits } },
		})
		local alice = sim.Players[1]
		Harness.StepUntil(sim, function()
			return Harness.Ready(sim, alice)
		end, 600, "Ready")
		Harness.Frames(sim, 30)
		local ps = Harness.PlayerState(sim, alice)
		local function play(act: () -> ()): number
			ps.Uncharged, ps.UnchargedAt = 100, math.huge
			act()
			Harness.Frames(sim, 30)
			return ps.Uncharged
		end
		return sim, alice, ps, play
	end

	it("what an Unordered event, a request and a server's call bring along is paid for with them", function()
		local sim, alice, ps, play = busy(nil)
		local client, heard, cancelled = sim.As(alice), 0, 0
		local names = { "One", "Two", "Three", "Four" }
		for _, name in names do
			sim.Server[name].On(function()
				heard += 1
			end)
		end
		sim.Server.Wait.Handle(function(_, _, context)
			while not context.Cancelled do
				sim.Wait()
			end
			return 1
		end)
		client.Ask.Handle(function(v)
			return v
		end)
		local function race()
			for _ = 1, 60 do
				for _, name in names do
					for i = 1, 8 do
						client[name].Fire(i)
					end
				end
				Harness.Frames(sim, 1)
			end
		end
		expect(play(race)).toBe(100)
		expect(heard).toBe(1920)
		-- Delay datagrams by a tenth of a second so their other copies arrive first.
		local transport = Harness.Client(sim, alice).Transport
		local fire = transport.FireServer
		transport.FireServer = function(lane, ...)
			local args = table.pack(...)
			if lane == "U" then
				sim.Spawn(function()
					sim.Wait(0.1)
					fire(lane, table.unpack(args, 1, args.n))
				end)
			else
				fire(lane, ...)
			end
		end
		expect(play(race)).toBe(100)
		expect(heard).toBe(3840)
		transport.FireServer = fire
		expect(play(function()
			for i = 1, 60 do
				for _ = 1, 9 do
					sim.Spawn(sim.Server.Ask.Try, alice, i)
				end
				Harness.Frames(sim, 1)
			end
		end)).toBe(100)
		expect(play(function()
			for i = 1, 60 do
				local token = Net.CancelToken()
				for _ = 1, 4 do
					sim.Spawn(function()
						if client.Wait.Try(i, { Cancel = token }).Error == "Cancelled" then
							cancelled += 1
						end
					end)
				end
				Harness.Frames(sim, 1)
				token:Cancel()
			end
		end)).toBe(100)
		expect(cancelled > 0).toBe(true)
		expect(Buckets(ps).Events.Tokens > 0).toBe(true)
		expect(sim.ServerNet.Server.Score(alice)).toBe(0)
	end)

	-- The client fires 1,920 events per second at a quarter of a token each.
	local function racing(sim, alice)
		local names = { "One", "Two", "Three", "Four" }
		local count = { Heard = 0, Sent = 0, Least = math.huge }
		local ps = Harness.PlayerState(sim, alice)
		for _, name in names do
			sim.Server[name].On(function()
				count.Heard += 1
			end)
		end
		return count,
			function(frames: number)
				for _ = 1, frames do
					for _, name in names do
						for i = 1, 8 do
							sim.As(alice)[name].Fire(i)
							count.Sent += 1
						end
					end
					Harness.Frames(sim, 1)
					count.Least = math.min(count.Least, ps.Uncharged)
				end
			end
	end

	it("datagrams far ahead of a reliable remote that lags weigh what their events cost", function()
		local sim, alice, ps = busy(nil)
		local count, race = racing(sim, alice)
		local release = hold(sim, alice)
		race(420)
		release()
		Harness.Frames(sim, 600)
		expect(count.Heard).toBe(13440)
		expect(count.Least > whole(ps) - 100 and count.Least < whole(ps)).toBe(true)
		expect(sim.Violations(alice)).toEqual({})
	end)

	it("what a stall of twelve seconds makes the server refuse holds up nothing that comes after it", function()
		local sim, alice, ps = busy(nil)
		local count, race = racing(sim, alice)
		local release = hold(sim, alice, true)
		race(720)
		release()
		Harness.Frames(sim, 300)
		local refused = count.Sent - count.Heard
		-- The credit for the gap covers five seconds.
		expect(refused > 1000).toBe(true)
		race(60)
		Harness.Frames(sim, 30)
		expect(count.Sent - count.Heard).toBe(refused)
		expect(Buckets(ps).Events.Tokens >= 0).toBe(true)
		expect(sim.ServerNet.Server.Score(alice)).toBe(0)
	end)

	it("a whole EventsBurst of datagrams may come before the first of their reliable copies", function()
		local sim = track.Loopback(Burst, {
			Mode = "Integrity",
			Players = 1,
			Manual = true,
			Config = {
				Server = {
					Limits = { EventsPerSecond = 100, EventsBurst = 6000, RelFpsBurst = 60, UnrelBpsBurst = 65535 },
				},
			},
		})
		local alice = sim.Players[1]
		Harness.StepUntil(sim, function()
			return Harness.Ready(sim, alice)
		end, 600, "Ready")
		local heard = 0
		sim.Server.Race.On(function()
			heard += 1
		end)
		local release = hold(sim, alice)
		for i = 1, 5800 do
			sim.As(alice).Race.Fire(i % 256)
		end
		Harness.Frames(sim, 60)
		release()
		Harness.Frames(sim, 300)
		expect(heard).toBe(5800)
		expect(sim.Violations(alice)).toEqual({})
	end)

	it("only an Unordered event that is taken adds to it", function()
		local sim, alice = setup(0)
		local ps = Harness.PlayerState(sim, alice)
		ps.Uncharged, ps.UnchargedAt = 100, math.huge
		for i = 1, 10 do
			sim.As(alice).Chat.Fire(i)
		end
		Harness.Frames(sim, 10)
		expect(ps.Uncharged).toBe(100)
		-- Two accepted events add credit and the three rate
		-- refusals spend it, leaving 99.
		for number = 0, 4 do
			inject(sim, alice, "R", unordered(sim, alice, Open, "Rare", number), 1)
		end
		expect(ps.Uncharged).toBe(99)
	end)

	it("the budget follows RelFps, for a client's chunks, and its refill leaves what was paid in", function()
		local sim, alice, ps = busy({ RelFps = 240, RelFpsBurst = 480, MaxRelFrame = 128 })
		local full = whole(ps)
		ps.Uncharged, ps.UnchargedAt = full + 50, Harness.Server(sim).Clock.Now()
		sim.As(alice).Blob.Fire(buffer.create(1200))
		Harness.Frames(sim, 60)
		local left = ps.Uncharged
		-- The chunks spend some of the extra 50 credits.
		expect(left < full + 50 and left > full + 20).toBe(true)
		ps.Uncharged = 0
		sim.As(alice).Blob.Fire(buffer.create(1200))
		Harness.Frames(sim, 60)
		-- A refill of 1,716 per second for 0.9 s puts the balance above 1,400.
		expect(ps.Uncharged > 1400).toBe(true)
		ps.Uncharged, ps.UnchargedAt = 0, -math.huge
		sim.As(alice).Blob.Fire(buffer.create(1200))
		Harness.Frames(sim, 60)
		expect(math.abs(ps.Uncharged - full) < 20).toBe(true)
	end)

	it("a low EventsPerSecond does not cut what a client may answer", function()
		local sim = track.Loopback(Asked, {
			Mode = "Integrity",
			Players = 1,
			Config = { Server = { Limits = { EventsPerSecond = 20, EventsBurst = 40 } } },
		})
		local alice = sim.Players[1]
		sim.As(alice).Ask.Handle(function(v)
			return v
		end)
		sim.Run(1)
		local answered = 0
		expect(spent(sim, alice, function()
			for i = 1, 120 do
				for _ = 1, 8 do
					sim.Spawn(function()
						if sim.Server.Ask.Try(alice, i) then
							answered += 1
						end
					end)
				end
				Harness.Frames(sim, 1)
			end
			sim.Run(0.2)
		end)).toBe(0)
		expect(answered).toBe(960)
	end)

	local CTRL = Harness.Internal.Const.Ctrl
	local floods = {
		["copies of a number it was charged for"] = function(sim, alice)
			local one = unordered(sim, alice, Open, "Race", 0)
			inject(sim, alice, "U", one, 1)
			return "U", one, 120
		end,
		["Unordered datagrams of a revoked define"] = function(sim, alice)
			return "U", unordered(sim, alice, Shop, "Rush", 0), 120
		end,
		["cancels of calls it never made"] = function()
			return "R", { 0, CTRL.RpcCancel, 99 }, 250
		end,
		["answers to calls it never got"] = function()
			return "R", { 0, CTRL.RpcRes, 99, 0 }, 250
		end,
	}
	for name, start in floods do
		it(`{name} are free up to a budget, then owe a token each`, function()
			local sim, alice = setup(0)
			-- The client keeps its ids for the 0.5 s it takes the revoke to arrive.
			Harness.MockNet.SetConditions(sim._MockNet, { Latency = 0.5 })
			sim.ServerNet.Server.Revoke(alice, "RefusedRecordsShop")
			local ps = Harness.PlayerState(sim, alice)
			local lane, one, count
			local cost = spent(sim, alice, function()
				lane, one, count = start(sim, alice)
				for _ = 1, 10 do
					inject(sim, alice, lane, one, count)
				end
			end)
			expect(cost).toBe(if string.find(name, "charged") then 1 else 0)
			-- Reduce the full allowance to 6,000 to shorten the run.
			ps.Uncharged -= whole(ps) - 6000
			for _ = 1, 180 do
				inject(sim, alice, lane, one, count)
				Harness.Frames(sim, 1)
			end
			expect(Buckets(ps).Events.Tokens < 1).toBe(true)
			expect(sim.ServerNet.Server.Score(alice) < 10).toBe(true)
		end)
	end

	it("second copies in one frame are free up to the budget as well", function()
		local sim, alice = setup(0)
		local ps = Harness.PlayerState(sim, alice)
		for number = 0, 99 do
			local one = unordered(sim, alice, Open, "Race", number)
			inject(sim, alice, "U", one, 1)
			inject(sim, alice, "R", one, 200)
			Harness.Frames(sim, 1)
		end
		expect(Buckets(ps).Events.Tokens < 1).toBe(true)
	end)
end)
