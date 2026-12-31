--!nonstrict
-- Core/Kept runs remote handlers on a shared thread so the engine's fresh thread for
-- each event avoids growing its stack for Signet's receive path.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local Kept = require(ReplicatedStorage.Packages.Signet.Core.Kept)
local t = Net.T

local track = Harness.Tracker()
afterEach(function()
	track.Cleanup()
end)

-- Kept.Handler passes arg before the event arguments to owner[name]. Bind it once to
-- isolate the calls.
local function handler(fn)
	return Kept.Handler({
		Run = function(_arg, ...)
			return fn(...)
		end,
	}, "Run", nil)
end

describe("Kept.Handler", function()
	it("calls the owner's function of that name as it is at each call, the bound argument first", function()
		local owner, seen = {}, {}
		function owner.Take(bound, a, b)
			table.insert(seen, { "first", bound, a, b })
		end
		local relay = Kept.Handler(owner, "Take", "rt")
		relay(1, 2)
		function owner.Take(bound, a, b)
			table.insert(seen, { "second", bound, a, b })
		end
		relay(3)
		expect(seen).toEqual({ { "first", "rt", 1, 2 }, { "second", "rt", 3 } })
	end)

	it("runs every call on one thread other than the caller's, with its arguments", function()
		local seen, args = {}, {}
		local relay = handler(function(a, b)
			table.insert(seen, coroutine.running())
			table.insert(args, { a, b })
		end)
		for i = 1, 3 do
			relay(i, i * 10)
		end
		expect(#seen).toBe(3)
		expect(seen[1]).never.toBe(coroutine.running())
		expect(seen[2]).toBe(seen[1])
		expect(seen[3]).toBe(seen[1])
		expect(args).toEqual({ { 1, 10 }, { 2, 20 }, { 3, 30 } })
	end)

	it("passes every argument, trailing nils included, on the kept thread", function()
		local counts, threads = {}, {}
		local relay = handler(function(...)
			table.insert(counts, select("#", ...))
			table.insert(threads, coroutine.running())
		end)
		relay("a")
		relay("a", nil)
		relay("a", "b", "c")
		relay()
		expect(counts).toEqual({ 1, 2, 3, 0 })
		for _, thread in threads do
			expect(thread).toBe(threads[1])
		end
	end)

	it("keeps nothing of the last call while parked", function()
		local weak = setmetatable({}, { __mode = "v" })
		local relay = handler(function(_) end)
		relay({ "payload" } :: any)
		weak[1] = nil
		do
			local payload = { "payload" }
			weak[1] = payload
			relay(payload)
		end
		for _ = 1, 3 do -- full collection cycles as in Collect.spec
			local sentinel = setmetatable({}, { __mode = "k" })
			sentinel[{}] = true
			local spins = 0
			while next(sentinel) ~= nil and spins < 50000000 do
				local _ = table.create(32)
				spins += 1
			end
		end
		expect(weak[1]).toBeNil()
	end)

	it("takes a new thread once the old one is dropped, though in the middle of a call", function()
		local seen = {}
		local relay = handler(function(drop)
			table.insert(seen, coroutine.running())
			if drop then
				Kept.Drop()
			end
		end)
		for _, drop in { false, false, true, false, false } do
			relay(drop)
		end
		expect({ seen[2] == seen[1], seen[3] == seen[2], seen[4] == seen[3], seen[5] == seen[4] }).toEqual({
			true,
			true,
			false,
			true,
		})
	end)

	it("runs a re-entrant call at once and in order, and keeps the thread", function()
		local order, threads = {}, {}
		local relay
		relay = handler(function(depth)
			table.insert(threads, coroutine.running())
			table.insert(order, `in{depth}`)
			if depth < 3 then
				relay(depth + 1)
			end
			table.insert(order, `out{depth}`)
		end)
		relay(1)
		expect(order).toEqual({ "in1", "in2", "in3", "out3", "out2", "out1" })
		relay(3)
		expect(#threads).toBe(4)
		for _, thread in threads do
			expect(thread).toBe(threads[1])
		end
	end)

	it("raises a handler's error with its message and runs the next call", function()
		local fail = true
		local ran = 0
		local relay = handler(function(x)
			ran += 1
			if fail then
				error("boom " .. x, 0)
			end
		end)
		local ok, err = pcall(relay, "one")
		expect(ok).toBe(false)
		-- Match only the message because the test host adds a traceback.
		expect((string.find(tostring(err), "boom one", 1, true))).never.toBeNil()
		fail = false
		relay("two")
		expect(ran).toBe(2)
	end)

	it("lets the owner clean up once after a handler that never ended", function()
		local owner, seen = {}, {}
		function owner.Take(name, v)
			table.insert(seen, `{name} {v}`)
			if v == "stop" then
				error("stopped", 0)
			end
		end
		function owner.Cut(name)
			table.insert(seen, `cut {name}`)
		end
		local one, two = Kept.Handler(owner, "Take", "one"), Kept.Handler(owner, "Take", "two")
		pcall(one, "stop")
		two(1)
		two(2)
		pcall(one, "stop")
		Kept.Check()
		Kept.Check()
		one(3)
		expect(seen).toEqual({ "one stop", "cut one", "two 1", "two 2", "one stop", "cut one", "one 3" })
	end)

	it("numbers a handler that finds the kept thread dead, too", function()
		local owner, turns, thread = {}, {}, nil
		function owner.Take()
			thread = coroutine.running()
			table.insert(turns, Kept.Turn)
		end
		local relay = Kept.Handler(owner, "Take", nil)
		relay()
		coroutine.close(thread)
		relay()
		expect(turns[2]).toBe(turns[1] + 1)
	end)

	it("cleans up nothing while a handler runs, waits or left its error to Left", function()
		local owner, seen, waiting = {}, {}, nil
		local relay
		function owner.Take(_, v)
			table.insert(seen, v)
			if v == "nested" then
				Kept.Check()
				relay("inner")
			elseif v == "wait" then
				waiting = coroutine.running()
				coroutine.yield()
			elseif v == "fail" then
				Kept.Left = function() end
				error("failed", 0)
			end
		end
		function owner.Cut()
			table.insert(seen, "cut")
		end
		relay = Kept.Handler(owner, "Take", nil)
		for _, v in { "nested", "wait", "fail", "last" } do
			relay(v)
			Kept.Check()
		end
		coroutine.resume(waiting)
		expect(seen).toEqual({ "nested", "inner", "wait", "fail", "last" })
	end)

	it("returns when a handler yields, takes later calls and lets the yielded one finish", function()
		local yielded: thread? = nil
		local done = {}
		local relay = handler(function(x)
			if x == "wait" then
				yielded = coroutine.running()
				coroutine.yield()
			end
			table.insert(done, x)
		end)
		relay("wait")
		expect(yielded).never.toBeNil()
		relay("after")
		expect(done).toEqual({ "after" })
		coroutine.resume(yielded :: thread)
		expect(done).toEqual({ "after", "wait" })
		expect(coroutine.status(yielded :: thread)).toBe("dead")
		relay("later")
		expect(done).toEqual({ "after", "wait", "later" })
	end)

	it("starts nothing when game code resumes the parked thread", function()
		local thread: thread? = nil
		local seen = {}
		local relay = handler(function(x)
			thread = coroutine.running()
			table.insert(seen, x)
		end)
		relay(1)
		local parked = thread
		coroutine.resume(parked :: thread, function()
			table.insert(seen, "stray")
		end)
		relay(2)
		expect(seen).toEqual({ 1, 2 })
		expect(thread).toBe(parked)
	end)

	it("loses no call after game code closed the parked thread", function()
		local thread: thread? = nil
		local count = 0
		local relay = handler(function()
			thread = coroutine.running()
			count += 1
		end)
		relay(1)
		coroutine.close(thread :: thread)
		relay(2)
		expect(count).toBe(2)
		relay(3)
		expect(count).toBe(3)
	end)
end)

describe("receiving on the kept thread", function()
	for _, mode in Harness.Modes do
		it(`decodes server and client frames on one thread, not the caller's ({mode})`, function()
			local readers: { [string]: { thread } } = { Server = {}, Client = {} }
			local side = "None"
			local function tag(name)
				return t.Custom({
					Id = "KeptReceive" .. name,
					MinSize = 1,
					MaxSize = 1,
					Write = function(b, o, v)
						buffer.writeu8(b, o, v)
						return 1
					end,
					Read = function(b, o)
						if readers[side] ~= nil then
							table.insert(readers[side], coroutine.running())
						end
						return buffer.readu8(b, o), 1
					end,
				})
			end
			local bundle = Net.Define("KeptReceive" .. mode, {
				Up = Net.ToServer(tag("Up" .. mode), { AllowCustom = true }),
				Down = Net.ToClient(tag("Down" .. mode)),
			})
			local sim = track.Loopback(bundle, { Mode = mode })
			local player = sim.Players[1]
			-- Give each event a fresh thread as the engine does.
			local mock = sim._MockNet
			for _, lists in { mock.ServerHandlers, mock.Conns[player].Listeners } do
				for _, lane in { "R", "B", "U", "V" } do
					for _, slot in lists[lane] or {} do
						local fn = slot.Fn
						slot.Fn = function(...)
							local ok, err = coroutine.resume(coroutine.create(fn), ...)
							assert(ok, err)
						end
					end
				end
			end
			local up, down = {}, {}
			sim.Server.Up.On(function(_, v)
				table.insert(up, v)
			end)
			sim.As(player).Down.On(function(v)
				table.insert(down, v)
			end)
			for i = 1, 3 do
				-- The client's own send also runs Read.
				side = "None"
				sim.As(player).Up.Fire(i)
				side = "Server"
				sim.Step()
				side = "Client"
				sim.Server.Down.Fire(player, i)
				sim.Step()
			end
			expect(up).toEqual({ 1, 2, 3 })
			expect(down).toEqual({ 1, 2, 3 })
			for _, list in readers do
				expect(#list >= 3).toBe(true)
				for _, thread in list do
					expect(thread).toBe(list[1])
					expect(thread).never.toBe(coroutine.running())
				end
			end
		end)
	end
end)
