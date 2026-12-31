--!nonstrict
-- Exercises the Shop example's typed domain errors and idempotent purchases.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Kit = require(script.Parent.Kit)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Kit.Net
local t = Net.T

-- ReplicatedStorage/Shared/Net/Shop.luau
local Item = t.Struct({ id = t.U16, name = t.String(32), rarity = t.Enum("common", "rare", "epic") })

local Shop = Net.Define("Shop", {
	Buy = Net.Call(
		{ item = t.U16, qty = t.Int(1, 99) },
		t.Result({ coins = t.U32, item = Item }, t.Enum("not-enough-coins", "sold-out", "unknown-item")),
		{ Timeout = 8, InFlight = 1, Idempotent = true, RateLimit = "Economy" }
	),
	Catalog = Net.Call(t.None, t.Array(Item, 200)),
	Confirm = Net.CallClient(t.String(80), t.Bool, { Timeout = 15 }),
	Stock = Net.ToClient(t.Map(t.U16, t.U16, 200)),
})

local track = Kit.Tracker()
afterEach(track.Cleanup)

local RARITIES = { "common", "rare", "epic" }

local function describeItem(id: number)
	return { id = id, name = `Item #{id}`, rarity = RARITIES[id % 3 + 1] }
end

-- The server script: a wallet per player, a catalog of 200 items, a stock table. Returns the shop state.
local function serverScript(sim, options)
	local shop = sim.Server
	local state = { Wallet = {}, Owned = {}, Handled = 0, Stock = {} }
	for id = 1, 200 do
		state.Stock[id] = 3
	end
	shop.Buy.Handle(function(player, request)
		state.Handled += 1
		if options and options.Slow then
			sim._ServerRuntime.Scheduler.Wait(options.Slow)
		end
		local stock = state.Stock[request.item]
		if stock == nil then
			return { Ok = false, Error = "unknown-item" }
		end
		if stock < request.qty then
			return { Ok = false, Error = "sold-out" }
		end
		local price = 10 * request.qty
		local coins = state.Wallet[player] or 0
		if coins < price then
			return { Ok = false, Error = "not-enough-coins" }
		end
		-- charge and grant in ONE atomic step
		state.Wallet[player] = coins - price
		state.Stock[request.item] = stock - request.qty
		state.Owned[player] = (state.Owned[player] or 0) + request.qty
		return Net.Ok({ coins = state.Wallet[player], item = describeItem(request.item) })
	end)
	shop.Catalog.Handle(function(_player)
		local items = {}
		for id = 1, 200 do
			table.insert(items, describeItem(id))
		end
		return items
	end)
	return state
end

for _, mode in Kit.Modes do
	describe(`the Shop in Mode {mode}`, function()
		it("sells with domain errors as data and charges an idempotent purchase once", function()
			local sim = track.Loopback(Shop, { Mode = mode, Players = 3, Seed = 21, Conditions = Kit.Realistic })
			local alice, bob, carol = sim.Players[1], sim.Players[2], sim.Players[3]
			local state = serverScript(sim)
			state.Wallet[alice], state.Wallet[bob], state.Wallet[carol] = 100, 5, 1000

			local replies = {}
			for i, player in sim.Players do
				local shop = sim.As(player)
				sim.Spawn(function()
					local key = `purchase-{i}-1`
					local first = shop.Buy.Invoke({ item = 11 + i, qty = 2 }, { Key = key })
					-- a retry with the SAME key (a lost-reply retry) replays the stored reply
					local again = shop.Buy.Invoke({ item = 11 + i, qty = 2 }, { Key = key })
					local unknown = shop.Buy.Try({ item = 999, qty = 1 }, { Key = `purchase-{i}-2` })
					replies[player] = { first, again, unknown }
				end)
			end
			Kit.Until(sim, function()
				return replies[alice] ~= nil and replies[bob] ~= nil and replies[carol] ~= nil
			end, 10, "every purchase settled")

			local bought = { coins = 80, item = { id = 12, name = "Item #12", rarity = "common" } }
			expect(replies[alice][1]).toEqual({ Ok = true, Value = bought })
			expect(replies[alice][2]).toEqual(replies[alice][1])
			expect(replies[bob][1]).toEqual({ Ok = false, Error = "not-enough-coins" })
			expect(replies[bob][2]).toEqual({ Ok = false, Error = "not-enough-coins" })
			local carolBought = { coins = 980, item = { id = 14, name = "Item #14", rarity = "epic" } }
			expect(replies[carol][1]).toEqual({ Ok = true, Value = carolBought })
			expect(replies[carol][2]).toEqual(replies[carol][1])
			for _, player in sim.Players do
				-- Try wraps the reply: the transport said Ok, the shop said "unknown-item"
				expect(replies[player][3]).toEqual({ Ok = true, Value = { Ok = false, Error = "unknown-item" } })
			end
			-- 3 players x 2 distinct keys: the replays never reached the handler
			expect(state.Handled).toBe(6)
			expect(state.Owned[alice]).toBe(2)
			expect(state.Owned[bob]).toBeNil()
			expect(state.Owned[carol]).toBe(2)
			expect(state.Stock[12]).toBe(1)
			expect(state.Stock[13]).toBe(3)
			expect(state.Stock[14]).toBe(1)
			for _, player in sim.Players do
				expect(#sim.Violations(player)).toBe(0)
			end
		end)

		it("returns a 200-item catalog through Try and pushes the stock map", function()
			local sim = track.Loopback(Shop, { Mode = mode, Players = 3, Seed = 22, Conditions = Kit.Realistic })
			serverScript(sim)
			local catalogs, stocks = {}, {}
			for _, player in sim.Players do
				sim.As(player).Stock.On(function(stock)
					stocks[player] = stock
				end)
				sim.Spawn(function()
					catalogs[player] = sim.As(player).Catalog.Try()
				end)
			end
			local stock = {}
			for id = 1, 200 do
				stock[id] = id % 7
			end
			sim.Server.Stock.FireAll(stock)
			Kit.Until(sim, function()
				for _, player in sim.Players do
					if catalogs[player] == nil or stocks[player] == nil then
						return false
					end
				end
				return true
			end, 10, "catalog and stock everywhere")
			for _, player in sim.Players do
				local reply = catalogs[player]
				expect(reply.Ok).toBe(true)
				expect(#reply.Value).toBe(200)
				expect(reply.Value[200]).toEqual(describeItem(200))
				expect(stocks[player]).toEqual(stock)
			end
		end)
	end)
end

describe("the Shop's call rules", function()
	it("answers Busy for a second Buy while the first is in flight (InFlight = 1)", function()
		local sim = track.Loopback(Shop, { Mode = "Integrity", Players = 2, Conditions = Kit.Realistic })
		local alice = sim.Players[1]
		local state = serverScript(sim, { Slow = 1 })
		state.Wallet[alice] = 100
		local first, second
		sim.Spawn(function()
			first = sim.As(alice).Buy.Try({ item = 1, qty = 1 }, { Key = "a" })
		end)
		sim.Spawn(function()
			second = sim.As(alice).Buy.Try({ item = 2, qty = 1 }, { Key = "b" })
		end)
		Kit.Until(sim, function()
			return first ~= nil and second ~= nil
		end, 5, "both calls settled")
		expect(first.Ok).toBe(true)
		expect(first.Value.Ok).toBe(true)
		expect(second).toEqual({ Ok = false, Error = "Busy" })
		expect(state.Handled).toBe(1)
		expect(#sim.Violations(alice)).toBe(0)
	end)

	it("refuses purchases above the Economy rate (2/s, burst 4) locally, with no strike", function()
		local sim = track.Loopback(Shop, { Mode = "Integrity", Players = 2, Conditions = Kit.Realistic })
		local alice = sim.Players[1]
		local state = serverScript(sim)
		state.Wallet[alice] = 10000
		local results = {}
		for n = 1, 8 do
			sim.Spawn(function()
				results[n] = sim.As(alice).Buy.Try({ item = n, qty = 1 }, { Key = `rate-{n}` })
			end)
			sim.Run(1 / 60)
			-- InFlight = 1: wait for each reply before the next purchase so only the rate limit can refuse
			Kit.Until(sim, function()
				return results[n] ~= nil
			end, 5, `purchase {n}`)
		end
		local ok, limited = 0, 0
		for _, r in results do
			if r.Ok then
				ok += 1
			else
				expect(r.Error).toBe("RateLimited")
				limited += 1
			end
		end
		expect(ok >= 4).toBe(true)
		expect(ok + limited).toBe(8)
		expect(state.Handled).toBe(ok)
		expect(#sim.Violations(alice)).toBe(0)
	end)

	it("asks a client to Confirm (the handler yields) and gets Disconnected when the player leaves", function()
		local sim = track.Loopback(Shop, { Mode = "Integrity", Players = 3, Conditions = Kit.Realistic })
		local alice, bob, carol = sim.Players[1], sim.Players[2], sim.Players[3]
		local questions = {}
		for _, player in { alice, bob, carol } do
			local rt = sim._ClientRuntime(player)
			sim.As(player).Confirm.Handle(function(question)
				table.insert(questions, { player, question })
				rt.Scheduler.Wait(if player == carol then 5 else 0.3)
				return player == alice
			end)
		end
		local answers = {}
		for _, player in { alice, bob, carol } do
			sim.Spawn(function()
				answers[player] = sim.Server.Confirm.Try(player, "Reset your house?")
			end)
		end
		Kit.Until(sim, function()
			return answers[alice] ~= nil and answers[bob] ~= nil and #questions == 3
		end, 5, "alice and bob answered")
		expect(answers[alice]).toEqual({ Ok = true, Value = true })
		expect(answers[bob]).toEqual({ Ok = true, Value = false })
		expect(answers[carol]).toBeNil()
		for _, q in questions do
			expect(q[2]).toBe("Reset your house?")
		end
		sim.RemovePlayer(carol)
		Kit.Until(sim, function()
			return answers[carol] ~= nil
		end, 2, "carol's call settled")
		expect(answers[carol]).toEqual({ Ok = false, Error = "Disconnected" })
	end)

	it("raises a CallFailure from Invoke for a transport failure and keeps domain errors as data", function()
		local sim = track.Loopback(Shop, { Mode = "Integrity", Players = 1, Conditions = Kit.Realistic })
		local alice = sim.Players[1]
		-- no Catalog handler: the call waits min(timeout, 5 s) server-side, then NoHandler
		local ok, failure = nil, nil
		sim.Spawn(function()
			ok, failure = pcall(sim.As(alice).Catalog.Invoke)
		end)
		Kit.Until(sim, function()
			return ok ~= nil
		end, 8, "Catalog settled")
		expect(ok).toBe(false)
		expect(Net.IsCallFailure(failure)).toBe(true)
		expect(failure.Error).toBe("NoHandler")
		expect(failure.Call).toBe("Shop.Catalog")
		expect(tostring(failure)).toContain("Shop.Catalog")
	end)

	it("cancels a slow purchase from the client with a CancelToken; the server still settles once", function()
		local sim = track.Loopback(Shop, { Mode = "Integrity", Players = 2, Conditions = Kit.Realistic })
		local alice = sim.Players[1]
		local state = serverScript(sim, { Slow = 2 })
		state.Wallet[alice] = 100
		local token = Net.CancelToken()
		local reply
		sim.Spawn(function()
			reply = sim.As(alice).Buy.Try({ item = 5, qty = 1 }, { Key = "cancel-me", Cancel = token })
		end)
		sim.Run(0.5)
		token:Cancel()
		expect(token.Cancelled).toBe(true)
		sim.Run(1 / 60)
		expect(reply).toEqual({ Ok = false, Error = "Cancelled" })
		-- Cancellation must leave the purchase charged exactly once.
		sim.Run(3)
		expect(state.Handled).toBe(1)
		expect(state.Wallet[alice]).toBe(90)
		-- the same key later replays the stored reply instead of charging again
		local replay
		sim.Spawn(function()
			replay = sim.As(alice).Buy.Try({ item = 5, qty = 1 }, { Key = "cancel-me" })
		end)
		Kit.Until(sim, function()
			return replay ~= nil
		end, 3, "the replay")
		expect(replay.Ok).toBe(true)
		expect(replay.Value.Ok).toBe(true)
		expect(replay.Value.Value.coins).toBe(90)
		expect(state.Handled).toBe(1)
		expect(#sim.Violations(alice)).toBe(0)
	end)

	it("answers NoHandler for a Confirm the client never handles, within the 5 s no-handler wait", function()
		local sim = track.Loopback(Shop, { Mode = "Integrity", Players = 1, Conditions = Kit.Realistic })
		local alice = sim.Players[1]
		local answer
		sim.Spawn(function()
			answer = sim.Server.Confirm.Try(alice, "Anyone there?")
		end)
		Kit.Until(sim, function()
			return answer ~= nil
		end, 7, "Confirm settled")
		expect(answer).toEqual({ Ok = false, Error = "NoHandler" })
	end)

	it("requires a Key on an idempotent call at the caller's line", function()
		local sim = track.Loopback(Shop, { Players = 1 })
		local thrown
		sim.Spawn(function()
			local ok, err = pcall(sim.As(sim.Players[1]).Buy.Try, { item = 1, qty = 1 })
			thrown = if ok then "no error" else tostring(err)
		end)
		sim.Step(1)
		expect(thrown).toContain("Key")
	end)
end)
