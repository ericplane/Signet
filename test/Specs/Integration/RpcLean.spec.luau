--!nonstrict
-- A completed call's record can be reused. Its handler context must remain unique.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local Rpc = require(ReplicatedStorage.Packages.Signet.Rpc.Rpc)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local Bundle = Net.Define("IntegrationRpcLean", {
	Echo = Net.Call(t.U16, t.U32, { InFlight = 8 }),
	Hold = Net.Call(t.U16, t.U32, { Timeout = 2, InFlight = 8 }),
	Grant = Net.Call(t.U16, t.U32, { Idempotent = true }),
	Ask = Net.CallClient(t.U8, t.U8, { Timeout = 1 }),
	Maybe = Net.Call(t.U8, t.Optional(t.Struct({ v = t.U16 })), { InFlight = 8 }),
	Order = Net.Call(t.U16, t.U32, { Idempotent = true, Timeout = 1 }),
	Trio = Net.Call(t.U8, t.Struct({ a = t.U16, m = t.Raw.F32, z = t.U16 }), { InFlight = 8 }),
})

local track = Harness.Tracker()
afterEach(track.Cleanup)

-- Start a client call on a simulation thread and return a function that reads its Try
-- result. The result is nil until the call settles.
local function try(sim, player, name, ...)
	local result
	local args = table.pack(...)
	sim.Spawn(function()
		result = sim.As(player)[name].Try(table.unpack(args, 1, args.n))
	end)
	return function()
		return result
	end
end

for _, mode in Harness.Modes do
	describe(`lean server calls in Mode {mode}`, function()
		it("runs handlers that return on one parked thread, and gives the next call a new one after a yield", function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local alice = sim.Players[1]
			local ps = Harness.PlayerState(sim, alice)
			local threads, records, parked = {}, {}, nil
			sim.Server.Echo.Handle(function(_, v)
				table.insert(threads, coroutine.running())
				table.insert(records, select(2, next(ps.RpcIn)))
				if v == 99 then
					parked = coroutine.running()
					coroutine.yield()
				end
				return v
			end)
			for i = 1, 3 do
				expect(sim.Await(function()
					return sim.As(alice).Echo.Invoke(i)
				end)).toBe(i)
			end
			expect(threads[2]).toBe(threads[1])
			expect(threads[3]).toBe(threads[1])
			expect(type(records[1])).toBe("table")
			expect(records[2]).toBe(records[1])
			expect(records[3]).toBe(records[1])
			local held = try(sim, alice, "Echo", 99)
			sim.Step(3)
			expect(parked).toBe(threads[1])
			expect(sim.Await(function()
				return sim.As(alice).Echo.Invoke(4)
			end)).toBe(4)
			expect(threads[5]).never.toBe(threads[1])
			coroutine.resume(parked)
			sim.Step(3)
			expect(held()).toEqual({ Ok = true, Value = 99 })
		end)

		it(
			"a yielding handler whose player left finishes without a reply, a slot or a reference to that player",
			function()
				local sim = track.Loopback(Bundle, { Mode = mode, Players = 2 })
				local alice, bob = sim.Players[1], sim.Players[2]
				local srt = Harness.Server(sim)
				local parked, contexts = {}, {}
				local alicePs = Harness.PlayerState(sim, alice)
				sim.Server.Hold.Handle(function(player, v, ctx)
					contexts[v] = ctx
					if player == alice then
						table.insert(parked, coroutine.running())
						coroutine.yield()
					end
					return player.UserId * 1000 + v
				end)
				local aliceCall = try(sim, alice, "Hold", 1)
				sim.Step(3)
				expect(#parked).toBe(1)
				expect(srt.Rpc.In[alicePs.RpcIn] == alicePs).toBe(true)
				sim.RemovePlayer(alice)
				sim.Step(1)
				expect(aliceCall()).toEqual({ Ok = false, Error = "Disconnected" })
				expect(contexts[1].Cancelled).toBe(true)
				expect(srt.Rpc.In[alicePs.RpcIn]).toBeNil()
				-- Alice's handler finishes between Bob's calls so his later requests
				-- can reuse its record.
				local first = try(sim, bob, "Hold", 2)
				sim.Step(3)
				coroutine.resume(parked[1])
				local second = try(sim, bob, "Hold", 3)
				sim.Step(3)
				expect(first()).toEqual({ Ok = true, Value = bob.UserId * 1000 + 2 })
				expect(second()).toEqual({ Ok = true, Value = bob.UserId * 1000 + 3 })
				expect(contexts[3]).never.toBe(contexts[1])
				expect(contexts[3].Cancelled).toBe(false)
				local ps = Harness.PlayerState(sim, bob)
				expect(ps.RpcInFlight).toBe(0)
				expect(ps.Zombies).toBe(0)
				expect(next(ps.RpcIn)).toBeNil()
				expect(Harness.Leaks(srt, alice)).toEqual({})
				expect(#sim.Violations(bob)).toBe(0)
			end
		)

		it("an erroring handler answers its own caller, and the next call starts clean", function()
			local sim = track.Loopback(Bundle, { Mode = mode, Players = 2 })
			local alice, bob = sim.Players[1], sim.Players[2]
			local contexts = {}
			sim.Server.Echo.Handle(function(player, v, ctx)
				table.insert(contexts, ctx)
				if v == 13 then
					error("unlucky")
				end
				return player.UserId * 1000 + v
			end)
			local bad = try(sim, alice, "Echo", 13)
			local good = try(sim, bob, "Echo", 14)
			sim.Step(3)
			expect(bad()).toEqual({ Ok = false, Error = "HandlerError" })
			expect(good()).toEqual({ Ok = true, Value = bob.UserId * 1000 + 14 })
			local after = try(sim, alice, "Echo", 15)
			sim.Step(3)
			expect(after()).toEqual({ Ok = true, Value = alice.UserId * 1000 + 15 })
			expect(#contexts).toBe(3)
			expect(contexts[3]).never.toBe(contexts[1])
			expect(contexts[3]).never.toBe(contexts[2])
			expect(contexts[3].Cancelled).toBe(false)
			for _, player in sim.Players do
				local ps = Harness.PlayerState(sim, player)
				expect(ps.RpcInFlight).toBe(0)
				expect(next(ps.RpcIn)).toBeNil()
			end
		end)

		it("replays an idempotent key only to the player who made it, then forgets the key with the player", function()
			local sim = track.Loopback(Bundle, { Mode = mode, Players = 2 })
			local alice, bob = sim.Players[1], sim.Players[2]
			local srt = Harness.Server(sim)
			local runs, parked = 0, nil
			sim.Server.Grant.Handle(function(player, v)
				runs += 1
				local run = runs
				if player == alice and parked == nil then
					parked = coroutine.running()
					coroutine.yield()
				end
				return player.UserId * 1000 + v + run * 100
			end)
			local first = try(sim, alice, "Grant", 1, { Key = "order" })
			sim.Step(3)
			local duplicate = try(sim, alice, "Grant", 2, { Key = "order" })
			local bobs = try(sim, bob, "Grant", 3, { Key = "order" })
			sim.Step(3)
			expect(bobs()).toEqual({ Ok = true, Value = bob.UserId * 1000 + 3 + 200 })
			coroutine.resume(parked)
			sim.Step(3)
			local stored = alice.UserId * 1000 + 1 + 100
			expect(first()).toEqual({ Ok = true, Value = stored })
			expect(duplicate()).toEqual({ Ok = true, Value = stored })
			local replay = try(sim, alice, "Grant", 4, { Key = "order" })
			sim.Step(3)
			expect(replay()).toEqual({ Ok = true, Value = stored })
			expect(runs).toBe(2)
			local alicePs = Harness.PlayerState(sim, alice)
			expect(srt.Rpc.Idem[alicePs]).toBe(true)
			expect(srt.Rpc.Idem[Harness.PlayerState(sim, bob)]).toBe(true)
			sim.RemovePlayer(alice)
			sim.Step(1)
			expect(srt.Rpc.Idem[alicePs]).toBeNil()
			expect(Harness.Leaks(srt, alice)).toEqual({})
			expect(Harness.PlayerState(sim, bob).IdemCount).toBe(1)
		end)

		it("a context the handler keeps is never reused: later cancels and timeouts mark only their own", function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local alice = sim.Players[1]
			local kept, parked = {}, {}
			sim.Server.Hold.Handle(function(_, v, ctx)
				table.insert(kept, { Context = ctx, Deadline = ctx.Deadline })
				if v >= 10 then
					table.insert(parked, coroutine.running())
					coroutine.yield()
				end
				return v
			end)
			-- Each call returns immediately and frees its record for reuse.
			for i = 1, 3 do
				expect(sim.Await(function()
					return sim.As(alice).Hold.Invoke(i)
				end)).toBe(i)
			end
			local token = Net.CancelToken()
			local cancelled = try(sim, alice, "Hold", 10, { Cancel = token })
			sim.Step(3)
			token:Cancel()
			local timedOut = try(sim, alice, "Hold", 11)
			sim.Step(3)
			Harness.StepUntil(sim, function()
				return timedOut() ~= nil
			end, 60 * 6, "the held call timed out")
			expect(cancelled()).toEqual({ Ok = false, Error = "Cancelled" })
			expect(timedOut()).toEqual({ Ok = false, Error = "Timeout" })
			expect(#kept).toBe(5)
			for i = 1, 5 do
				for j = i + 1, 5 do
					expect(kept[i].Context).never.toBe(kept[j].Context)
				end
			end
			for i = 1, 3 do
				expect(kept[i].Context.Cancelled).toBe(false)
				expect(kept[i].Context.Deadline).toBe(kept[i].Deadline)
			end
			expect(kept[4].Context.Cancelled).toBe(true)
			expect(kept[5].Context.Cancelled).toBe(true)
			for _, thread in parked do
				-- Finishing a zombie must leave the context unchanged and send no
				-- reply.
				coroutine.resume(thread)
			end
			sim.Step(3)
			for i = 1, 3 do
				expect(kept[i].Context.Cancelled).toBe(false)
			end
			local ps = Harness.PlayerState(sim, alice)
			expect(ps.Zombies).toBe(0)
			expect(ps.RpcInFlight).toBe(0)
			expect(#sim.Violations(alice)).toBe(0)
		end)

		it("decodes each reply on its own: a nil reply after a table reply in one frame stays nil", function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local alice = sim.Players[1]
			sim.Server.Maybe.Handle(function(_, v)
				return if v % 2 == 0 then { v = v * 10 } else nil
			end)
			local results = {}
			for v = 1, 6 do
				results[v] = try(sim, alice, "Maybe", v)
			end
			sim.Step(3)
			for v = 1, 6 do
				expect(results[v]()).toEqual({ Ok = true, Value = if v % 2 == 0 then { v = v * 10 } else nil })
			end
			expect(results[2]().Value).never.toBe(results[4]().Value)
		end)

		it("times out an idempotent duplicate parked behind a timed-out call, and frees its slot", function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local alice = sim.Players[1]
			local srt = Harness.Server(sim)
			local ps = Harness.PlayerState(sim, alice)
			sim.Server.Order.Handle(function(_, v)
				coroutine.yield()
				return v
			end)
			local first = try(sim, alice, "Order", 1, { Key = "k" })
			Harness.StepUntil(sim, function()
				return first() ~= nil
			end, 60 * 3, "the first call timed out")
			expect(first()).toEqual({ Ok = false, Error = "Timeout" })
			srt.Rpc.Earliest = -math.huge
			-- The sweep removes Alice's empty call table from its set.
			Rpc.Sweep(srt, srt.Clock.Now())
			expect(srt.Rpc.In[ps.RpcIn]).toBeNil()
			local duplicate = try(sim, alice, "Order", 2, { Key = "k" })
			sim.Step(3)
			expect(ps.RpcInFlight).toBe(1)
			expect(srt.Rpc.In[ps.RpcIn]).toBe(ps)
			Harness.StepUntil(sim, function()
				return duplicate() ~= nil and ps.RpcInFlight == 0
			end, 60 * 3, "the parked duplicate timed out")
			expect(duplicate()).toEqual({ Ok = false, Error = "Timeout" })
			expect(next(ps.RpcIn)).toBeNil()
		end)

		it("two players calling at once each get only their own answers, contexts and slots", function()
			local sim = track.Loopback(Bundle, { Mode = mode, Players = 2 })
			local alice, bob = sim.Players[1], sim.Players[2]
			local seen, parked = {}, {}
			sim.Server.Echo.Handle(function(player, v, ctx)
				seen[ctx] = player
				if player == bob and v % 2 == 0 then
					table.insert(parked, coroutine.running())
					coroutine.yield() -- Bob's even calls finish between Alice's
				end
				return player.UserId * 1000 + v
			end)
			local results = {}
			for v = 1, 6 do
				for _, player in { alice, bob } do
					results[`{player.Name}:{v}`] = try(sim, player, "Echo", v)
				end
			end
			sim.Step(3)
			for _, thread in parked do
				coroutine.resume(thread)
			end
			sim.Step(3)
			local contexts = 0
			for _ in seen do
				contexts += 1
			end
			expect(contexts).toBe(12)
			for v = 1, 6 do
				for _, player in { alice, bob } do
					expect(results[`{player.Name}:{v}`]()).toEqual({ Ok = true, Value = player.UserId * 1000 + v })
				end
			end
			for _, player in { alice, bob } do
				local ps = Harness.PlayerState(sim, player)
				expect(ps.RpcInFlight).toBe(0)
				expect(next(ps.RpcIn)).toBeNil()
				expect(#sim.Violations(player)).toBe(0)
			end
			-- Both players' calls have ended, so the forced sweep must remove both
			-- tables from its set.
			local srt = Harness.Server(sim)
			expect(srt.Rpc.In[Harness.PlayerState(sim, bob).RpcIn]).never.toBeNil()
			srt.Rpc.Earliest = -math.huge
			Rpc.Sweep(srt, srt.Clock.Now())
			expect((next(srt.Rpc.In))).toBeNil()
		end)

		it("Sweep walks only sessions with calls in flight, and times out a call a timed-out caller started", function()
			local sim = track.Loopback(Bundle, { Mode = mode, Players = 3 })
			local alice, bob, carol = sim.Players[1], sim.Players[2], sim.Players[3]
			local srt = Harness.Server(sim)
			for _, player in sim.Players do
				sim.As(player).Ask.Handle(function()
					coroutine.yield()
					return 0
				end)
			end
			sim.Step(2)
			expect((next(srt.Rpc.Out))).toBeNil()
			local net = sim._MockNet
			local results = {}
			-- A server thread whose first call times out starts the next from inside
			-- Sweep's settle.
			sim.Spawn(function()
				results.First = sim.Server.Ask.Try(alice, 1)
				results.SecondStart = net.Now
				results.Second = sim.Server.Ask.Try(bob, 2)
				results.SecondEnd = net.Now
			end)
			sim.Step(2)
			expect(srt.Rpc.Out[Harness.Session(sim, alice)]).toBe(true)
			expect(srt.Rpc.Out[Harness.Session(sim, carol)]).toBeNil()
			Harness.StepUntil(sim, function()
				return results.Second ~= nil
			end, 60 * 5, "the second call timed out")
			expect(results.First).toEqual({ Ok = false, Error = "Timeout" })
			expect(results.Second).toEqual({ Ok = false, Error = "Timeout" })
			expect(results.SecondEnd - results.SecondStart < 1.6).toBe(true)
			-- Only sessions with live calls should remain in the sweep.
			expect(srt.Rpc.Out[Harness.Session(sim, alice)]).toBeNil()
			expect(srt.Rpc.Out[Harness.Session(sim, bob)]).toBe(true)
			srt.Rpc.Earliest = -math.huge
			Rpc.Sweep(srt, srt.Clock.Now())
			expect((next(srt.Rpc.Out))).toBeNil()
		end)

		it("a record a timed-out handler hands back serves the next call like a new one", function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local alice = sim.Players[1]
			local ps = Harness.PlayerState(sim, alice)
			local parked, records = {}, {}
			sim.Server.Hold.Handle(function(_, v)
				records[v] = select(2, next(ps.RpcIn))
				if v >= 10 then
					table.insert(parked, coroutine.running())
					coroutine.yield()
				end
				return v
			end)
			local timedOut = try(sim, alice, "Hold", 10)
			Harness.StepUntil(sim, function()
				return timedOut() ~= nil
			end, 60 * 6, "the held call timed out")
			expect(timedOut()).toEqual({ Ok = false, Error = "Timeout" })
			expect(ps.Zombies).toBe(1)
			-- The zombie finishes without replying and frees its record for the next
			-- request.
			coroutine.resume(parked[1])
			sim.Step(3)
			expect(ps.Zombies).toBe(0)
			local after = try(sim, alice, "Hold", 5)
			Harness.StepUntil(sim, function()
				return after() ~= nil
			end, 60 * 6, "the next call settled")
			expect(records[5]).toBe(records[10])
			expect(after()).toEqual({ Ok = true, Value = 5 })
			expect(ps.Zombies).toBe(0)
			expect(ps.RpcInFlight).toBe(0)
			expect(next(ps.RpcIn)).toBeNil()
			expect(#sim.Violations(alice)).toBe(0)
		end)

		it("a caller calling again while its player leaves is answered at the leave", function()
			local sim = track.Loopback(Bundle, { Mode = mode, Players = 2 })
			local alice = sim.Players[1]
			local srt = Harness.Server(sim)
			sim.As(alice).Ask.Handle(function()
				coroutine.yield()
				return 0
			end)
			sim.Step(2)
			local results = {}
			sim.Spawn(function()
				repeat
					local r = sim.Server.Ask.Try(alice, 1)
					table.insert(results, r.Error or "Ok")
				until r.Error ~= "Disconnected" or #results == 3
			end)
			sim.Step(2)
			local session = Harness.Session(sim, alice)
			expect(srt.Rpc.Out[session]).toBe(true)
			sim.RemovePlayer(alice)
			sim.Step(1)
			-- Settling a call in Close can resume its caller before the session has
			-- been removed.
			expect(results).toEqual({ "Disconnected", "Disconnected", "Disconnected" })
			expect(srt.Rpc.Out[session]).toBeNil()
			expect(next(session.RpcOut)).toBeNil()
			sim.Step(60 * 3)
			expect(results).toEqual({ "Disconnected", "Disconnected", "Disconnected" })
			expect((next(srt.Rpc.Out))).toBeNil()
			expect(Harness.Leaks(srt, alice)).toEqual({})
		end)

		it("Sweep never walks every player or session: with nothing in flight its sets are empty", function()
			local sim = track.Loopback(Bundle, { Mode = mode, Players = 12 })
			local srt = Harness.Server(sim)
			sim.Server.Echo.Handle(function(_, v)
				return v
			end)
			for _, player in sim.Players do
				expect(sim.Await(function()
					return sim.As(player).Echo.Invoke(1)
				end)).toBe(1)
			end
			srt.Rpc.Earliest = -math.huge
			Rpc.Sweep(srt, srt.Clock.Now())
			local walked = 0
			local function counting()
				return {
					__iter = function(tbl)
						walked += 1
						return next, tbl
					end,
				}
			end
			setmetatable(srt.PlayerStates, counting())
			setmetatable(srt.Sessions, counting())
			srt.Rpc.Earliest, srt.Rpc.IdemAt = -math.huge, -math.huge
			local ok, problem = pcall(Rpc.Sweep, srt, srt.Clock.Now())
			setmetatable(srt.PlayerStates, nil)
			setmetatable(srt.Sessions, nil)
			expect(problem).toBeNil()
			expect(ok).toBe(true)
			expect(walked).toBe(0)
			expect((next(srt.Rpc.Out))).toBeNil()
			expect((next(srt.Rpc.In))).toBeNil()
			expect((next(srt.Rpc.Idem))).toBeNil()
		end)
	end)
end

describe("struct replies", function()
	it("a field whose metamethods finish another call's reply leaves both replies whole", function()
		local sim = track.Loopback(Bundle)
		local alice = sim.Players[1]
		local parked = nil
		-- Encoding the raw field subtracts 0. The subtraction metamethod ends the
		-- parked call first.
		local sly = setmetatable({}, {
			__sub = function()
				if parked ~= nil then
					local thread = parked
					parked = nil
					coroutine.resume(thread)
				end
				return 0.5
			end,
		})
		sim.Server.Trio.Handle(function(_, v)
			if v == 1 then
				parked = coroutine.running()
				coroutine.yield()
				return { a = 111, m = 50, z = 222 }
			end
			return { a = 7, m = sly, z = 9 }
		end)
		local first = try(sim, alice, "Trio", 1)
		sim.Step(3)
		expect(parked).never.toBeNil()
		local second = try(sim, alice, "Trio", 2)
		sim.Step(3)
		expect(parked).toBeNil()
		expect(first()).toEqual({ Ok = true, Value = { a = 111, m = 50, z = 222 } })
		expect(second()).toEqual({ Ok = true, Value = { a = 7, m = 0.5, z = 9 } })
	end)

	it("a reply whose __index finishes another call's reply leaves both replies whole", function()
		local sim = track.Loopback(Bundle)
		local alice = sim.Players[1]
		local parked = nil
		-- Reading m runs __index, which ends the parked call before returning the
		-- field.
		local meta = {
			__index = function(_, key)
				if key == "m" and parked ~= nil then
					local thread = parked
					parked = nil
					coroutine.resume(thread)
				end
				return if key == "m" then 0.5 else nil
			end,
		}
		sim.Server.Trio.Handle(function(_, v)
			if v == 1 then
				parked = coroutine.running()
				coroutine.yield()
				return { a = 111, m = 50, z = 222 }
			end
			return setmetatable({ a = 7, z = 9 }, meta)
		end)
		local first = try(sim, alice, "Trio", 1)
		sim.Step(3)
		local second = try(sim, alice, "Trio", 2)
		sim.Step(3)
		expect(parked).toBeNil()
		expect(first()).toEqual({ Ok = true, Value = { a = 111, m = 50, z = 222 } })
		expect(second()).toEqual({ Ok = true, Value = { a = 7, m = 0.5, z = 9 } })
	end)
end)
