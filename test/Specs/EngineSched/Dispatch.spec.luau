--!nonstrict
-- Check how staged records reach listeners, Guards and Net.Iter, and when their queues
-- release a player's memory.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Fakes = require(script.Parent.Fakes)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local Dispatch = Fakes.Sched.Dispatch
local Rpc = Fakes.Sched.Rpc
local Const = Fakes.Const

Fakes.Hooks(JestGlobals)

local function stage(rt, ms, player, ...)
	local n = select("#", ...)
	local s, at = Dispatch.StageEvent(rt, ms, player, n)
	for i = 1, n do
		s[at + i - 1] = (select(i, ...))
	end
end

local function server(opts)
	local rt = Fakes.Runtime("Server", opts)
	return rt
end

describe("batch runner", function()
	it("reproduces the B-runner order: yields hand off, errors kill only their runner", function()
		local rt = server()
		local p1, p2, p3 = Fakes.Player(), Fakes.Player(), Fakes.Player()
		local ps1 = Fakes.PlayerState(rt, p1)
		Fakes.PlayerState(rt, p2)
		Fakes.PlayerState(rt, p3)
		local A = Fakes.Member(rt, { Name = "A", Kind = "ToServer" })
		local B = Fakes.Member(rt, { Name = "B", Kind = "ToServer" })
		local C = Fakes.Member(rt, { Name = "C", Kind = "ToServer", Codec = Fakes.Codec("none") })
		local D = Fakes.Member(rt, { Name = "D", Kind = "ToServer", Codec = Fakes.Codec("tuple2") })
		local log = {}
		local yielded = {}
		Dispatch.Connect(rt, A, function(_p, x)
			table.insert(log, "A" .. x)
		end, false)
		Dispatch.Connect(rt, B, function(_p, x)
			table.insert(log, "B-start" .. x)
			table.insert(yielded, coroutine.running())
			coroutine.yield()
			table.insert(log, "B-end" .. x)
		end, false)
		Dispatch.Connect(rt, C, function()
			error("boom")
		end, false)
		Dispatch.Connect(rt, D, function(_p, a, b)
			table.insert(log, "D" .. a .. b)
		end, false)

		stage(rt, A, p1, 1)
		stage(rt, B, p1, 2)
		stage(rt, C, p1)
		stage(rt, D, p2, "x", "y")
		Dispatch.Run(rt)
		local firstRunner = rt.Sched.Dispatch.Current
		expect(firstRunner).never.toBeNil()
		expect(ps1.SuspendedListeners).toBe(1)
		expect(B.Yielded).toBe(true)

		stage(rt, A, p3, 5)
		stage(rt, A, p3, 6)
		Dispatch.Run(rt)
		expect(rt.Sched.Dispatch.Current).toBe(firstRunner)

		local ok = coroutine.resume(yielded[1])
		expect(ok).toBe(true)
		expect(table.concat(log, ",")).toBe("A1,B-start2,Dxy,A5,A6,B-end2")
		expect(coroutine.status(yielded[1])).toBe("dead")
		expect(ps1.SuspendedListeners).toBe(0)
		local errors = Fakes.Called("Log.Throttled")
		expect(#errors).toBe(1)
		expect(errors[1][3]).toBe("LISTENER_ERROR")
		expect((string.find(errors[1][5], "boom", 1, true))).never.toBeNil()
	end)

	it("Studio: errors surface through Scheduler.Spawn and the frame continues", function()
		local rt = server({ Studio = true })
		local p = Fakes.Player()
		local A = Fakes.Member(rt, { Name = "A", Kind = "ToServer" })
		local seen = {}
		Dispatch.Connect(rt, A, function(_p, x)
			if x == 1 then
				error("studio boom")
			end
			table.insert(seen, x)
		end, false)
		stage(rt, A, p, 1)
		stage(rt, A, p, 2)
		Dispatch.Run(rt)
		expect(seen).toEqual({ 2 })
		expect(#rt._Sched.Errors).toBe(1)
		-- Native errors bypass the throttled reporter.
		expect(#Fakes.Called("Log.Throttled")).toBe(0)
	end)

	it("Studio: the parked runner resumes without the scheduler; its listener's error is raised there again", function()
		local rt = server({ Studio = true })
		local p = Fakes.Player()
		local A = Fakes.Member(rt, { Name = "A", Kind = "ToServer" })
		local seen = {}
		Dispatch.Connect(rt, A, function(_p, x)
			if x == 2 then
				error("parked boom")
			end
			table.insert(seen, x)
		end, false)
		local spawn = rt.Scheduler.Spawn
		local spawned = 0
		rt.Scheduler.Spawn = function(...)
			spawned += 1
			return spawn(...)
		end
		stage(rt, A, p, 1)
		-- The scheduler starts a fresh runner, which parks after dispatch.
		Dispatch.Run(rt)
		expect(spawned).toBe(1)
		stage(rt, A, p, 3)
		-- A parked runner needs only coroutine.resume.
		Dispatch.Run(rt)
		expect(spawned).toBe(1)
		stage(rt, A, p, 2)
		stage(rt, A, p, 4)
		Dispatch.Run(rt)
		expect(seen).toEqual({ 1, 3, 4 })
		expect(#rt._Sched.Errors).toBe(1)
		expect((string.find(rt._Sched.Errors[1], "parked boom", 1, true))).never.toBeNil()
		expect(#Fakes.Called("Log.Throttled")).toBe(0)
		rt.Scheduler.Spawn = spawn
	end)

	it("starts the second listener of an event while the first one yields", function()
		local rt = server()
		local p = Fakes.Player()
		local A = Fakes.Member(rt, { Name = "A", Kind = "ToServer" })
		local Z = Fakes.Member(rt, { Name = "Z", Kind = "ToServer" })
		local log = {}
		local held
		Dispatch.Connect(rt, A, function()
			table.insert(log, "L1-start")
			held = coroutine.running()
			coroutine.yield()
			table.insert(log, "L1-end")
		end, false)
		Dispatch.Connect(rt, A, function()
			table.insert(log, "L2")
		end, false)
		Dispatch.Connect(rt, Z, function()
			table.insert(log, "Z")
		end, false)
		stage(rt, A, p, 1)
		stage(rt, Z, p, 1)
		Dispatch.Run(rt)
		expect(table.concat(log, ",")).toBe("L1-start,L2,Z")
		coroutine.resume(held)
		expect(table.concat(log, ",")).toBe("L1-start,L2,Z,L1-end")
	end)

	it("never calls a listener after Disconnect returns, even for events already staged", function()
		local rt = server()
		local p = Fakes.Player()
		local A = Fakes.Member(rt, { Kind = "ToServer" })
		local calls = 0
		local second
		Dispatch.Connect(rt, A, function()
			second:Disconnect()
		end, false)
		second = Dispatch.Connect(rt, A, function()
			calls += 1
		end, false)
		stage(rt, A, p, 1)
		stage(rt, A, p, 2)
		Dispatch.Run(rt)
		expect(calls).toBe(0)
		expect(second.Connected).toBe(false)
	end)

	it("Once disconnects before its callback runs", function()
		local rt = server()
		local p = Fakes.Player()
		local A = Fakes.Member(rt, { Kind = "ToServer" })
		local calls, connectedInside = 0, nil
		local conn
		conn = Dispatch.Connect(rt, A, function()
			calls += 1
			connectedInside = conn.Connected
		end, true)
		stage(rt, A, p, 1)
		stage(rt, A, p, 2)
		Dispatch.Run(rt)
		expect(calls).toBe(1)
		expect(connectedInside).toBe(false)
	end)

	it("drops events of yielded members above 64 suspended threads per player", function()
		local rt = server()
		local p = Fakes.Player()
		local ps = Fakes.PlayerState(rt, p)
		local A = Fakes.Member(rt, { Kind = "ToServer" })
		local calls = 0
		Dispatch.Connect(rt, A, function()
			calls += 1
		end, false)
		A.Yielded = true
		ps.SuspendedListeners = 64
		stage(rt, A, p, 1)
		Dispatch.Run(rt)
		expect(calls).toBe(0)
		expect(A.Stats._Reasons.Suspended).toBe(1)
		ps.SuspendedListeners = 63
		stage(rt, A, p, 1)
		Dispatch.Run(rt)
		expect(calls).toBe(1)
	end)

	it("Rollback discards staged entries (structural error)", function()
		local rt = server()
		local A = Fakes.Member(rt, { Kind = "ToServer" })
		local calls = 0
		Dispatch.Connect(rt, A, function()
			calls += 1
		end, false)
		stage(rt, A, Fakes.Player(), 1)
		local mark = Dispatch.Mark(rt)
		stage(rt, A, Fakes.Player(), 2)
		stage(rt, A, Fakes.Player(), 3)
		Dispatch.Rollback(rt, mark)
		Dispatch.Run(rt)
		expect(calls).toBe(1)
	end)

	it("hands staged calls to Rpc.OnRequest with corr, key and verdict", function()
		local rt = server()
		local p = Fakes.Player()
		local F = Fakes.Member(rt, { Kind = "Call" })
		local original = Rpc.OnRequest
		local got
		Rpc.OnRequest = function(_rt, ms, player, corr, key, verdict, s, at, argc)
			got = { ms, player, corr, key, verdict, s[at], argc }
		end
		local s, at = Dispatch.StageCall(rt, F, p, 77, 1, "k", Const.Rpc.Rate)
		s[at] = 9
		Dispatch.Run(rt)
		Rpc.OnRequest = original
		expect(got).toEqual({ F, p, 77, "k", Const.Rpc.Rate, 9, 1 })
	end)

	it("routes Value records to Features/Values.Apply (client)", function()
		local rt = Fakes.Runtime("Client")
		local V = Fakes.Member(rt, { Kind = "Value" })
		stage(rt, V, nil, 5)
		Dispatch.Run(rt)
		local applied = Fakes.Called("Values.Apply")
		expect(#applied).toBe(1)
		expect(applied[1][3]).toBe(5)
	end)

	it("drops an event vetoed by a Net.Use inbound hook", function()
		local rt = server()
		local A = Fakes.Member(rt, { Kind = "ToServer" })
		local calls = 0
		Dispatch.Connect(rt, A, function()
			calls += 1
		end, false)
		Fakes.Set("Use.Active", function()
			return true
		end)
		Fakes.Set("Use.Inbound", function()
			return false
		end)
		stage(rt, A, Fakes.Player(), 1)
		Dispatch.Run(rt)
		expect(calls).toBe(0)
		expect(A.Stats._Reasons.UseVeto).toBe(1)
	end)

	it("keeps a received event on the plain path while Net.Use has no inbound hook", function()
		local rt = server()
		local A = Fakes.Member(rt, { Kind = "ToServer" })
		local got = {}
		Dispatch.Connect(rt, A, function(_p, x)
			table.insert(got, x)
		end, false)
		-- With only outbound middleware, the runner can call the listener directly.
		rt.Use = { Active = true, Inbound = {}, Outbound = { {} } }
		stage(rt, A, Fakes.Player(), 1)
		Dispatch.Run(rt)
		expect(got).toEqual({ 1 })
		expect(#Fakes.Called("Use.Active")).toBe(0)
		-- An inbound hook forces runEntry to check Use.
		rt.Use = { Active = true, Inbound = { {} }, Outbound = {} }
		stage(rt, A, Fakes.Player(), 2)
		Dispatch.Run(rt)
		expect(got).toEqual({ 1, 2 })
		expect(#Fakes.Called("Use.Active")).toBe(1)
	end)

	it("EmitLocal dispatches as if the event had arrived", function()
		local rt = Fakes.Runtime("Client")
		local A = Fakes.Member(rt)
		local got
		Dispatch.Connect(rt, A, function(a)
			got = a
		end, false)
		Dispatch.EmitLocal(rt, A, nil, 42)
		expect(got).toBe(42)
	end)
end)

describe("a run of one member's plain entries", function()
	-- A listener can change dispatch state between records for the same player and
	-- member.
	local function plain()
		local rt = server()
		rt.Use = { Active = false, Inbound = {}, Outbound = {} }
		return rt
	end
	-- Compare names because a deep comparison treats both fake players as equal.
	local function heard(rt, ms, log, names, act)
		return Dispatch.Connect(rt, ms, function(player, ...)
			table.insert(log, { ms.Record.Name, names[player], ... })
			if act then
				act(player, ...)
			end
		end, false)
	end
	-- The parser fills in the byte count after staging the entry.
	local function sized(rt, ms, player, bytes: number, ...)
		local n = select("#", ...)
		local s, at = Dispatch.StageEvent(rt, ms, player, n)
		s[at - Dispatch.EventArgs + Dispatch.BytesAt] = bytes
		for i = 1, n do
			s[at + i - 1] = (select(i, ...))
		end
	end

	it("gives every entry its own arguments, player and counters, and other members their turn", function()
		local rt = plain()
		local p1, p2 = Fakes.Player(), Fakes.Player()
		local names = { [p1] = "p1", [p2] = "p2" }
		local A = Fakes.Member(rt, { Name = "A", Kind = "ToServer" })
		local B = Fakes.Member(rt, { Name = "B", Kind = "ToServer" })
		local D = Fakes.Member(rt, { Name = "D", Kind = "ToServer", Codec = Fakes.Codec("tuple2") })
		local log = {}
		heard(rt, A, log, names)
		heard(rt, B, log, names)
		heard(rt, D, log, names)
		expect({ A._Plain == A.Listeners[1], B._Plain == B.Listeners[1], D._Plain == D.Listeners[1] }).toEqual({
			true,
			true,
			true,
		})
		sized(rt, A, p1, 2, 1)
		sized(rt, A, p1, 3, 2)
		sized(rt, A, p1, 5, 3)
		sized(rt, A, p2, 7, 4)
		sized(rt, B, p1, 11, 5)
		sized(rt, A, p1, 13, 6)
		sized(rt, D, p2, 17, "x", "y")
		sized(rt, D, p2, 19, "z", "w")
		Dispatch.Run(rt)
		expect(log).toEqual({
			{ "A", "p1", 1 },
			{ "A", "p1", 2 },
			{ "A", "p1", 3 },
			{ "A", "p2", 4 },
			{ "B", "p1", 5 },
			{ "A", "p1", 6 },
			{ "D", "p2", "x", "y" },
			{ "D", "p2", "z", "w" },
		})
		expect({ A.Stats.Received, A.Stats.BytesIn }).toEqual({ 5, 2 + 3 + 5 + 7 + 13 })
		expect({ B.Stats.Received, B.Stats.BytesIn, D.Stats.Received, D.Stats.BytesIn }).toEqual({ 1, 11, 2, 36 })
		expect(#Fakes.Called("Use.Active")).toBe(0)
	end)

	it("puts the next entry through an inbound hook its listener has just added", function()
		local rt = plain()
		local p = Fakes.Player()
		local A = Fakes.Member(rt, { Name = "A", Kind = "ToServer" })
		Fakes.Set("Use.Active", function()
			return true
		end)
		Fakes.Set("Use.Inbound", function()
			return false
		end)
		local log = {}
		heard(rt, A, log, { [p] = "p" }, function(_, x)
			if x == 1 then
				table.insert(rt.Use.Inbound, {})
			end
		end)
		stage(rt, A, p, 1)
		stage(rt, A, p, 2)
		stage(rt, A, p, 3)
		Dispatch.Run(rt)
		expect(log).toEqual({ { "A", "p", 1 } })
		expect(A.Stats._Reasons.UseVeto).toBe(2)
	end)

	it("shows the next entry to a tap its listener has just set", function()
		local rt = plain()
		local p = Fakes.Player()
		Fakes.PlayerState(rt, p)
		local A = Fakes.Member(rt, { Name = "A", Kind = "ToServer" })
		local seen = {}
		local log = {}
		heard(rt, A, log, { [p] = "p" }, function(_, x)
			if x == 1 then
				rt.Debug = {
					Tap = function(_dir, _player, _ms, lane, _bytes, value)
						table.insert(seen, { lane, value })
					end,
				}
			end
		end)
		stage(rt, A, p, 1)
		stage(rt, A, p, 2)
		stage(rt, A, p, 3)
		Dispatch.Run(rt)
		expect({ #log, seen }).toEqual({ 3, { { "R", 2 }, { "R", 3 } } })
	end)

	it("puts the next entry through a guard its listener has just added: the member is no longer plain", function()
		local rt = plain()
		local p = Fakes.Player()
		Fakes.PlayerState(rt, p)
		local A = Fakes.Member(rt, { Name = "A", Kind = "ToServer" })
		local log = {}
		heard(rt, A, log, { [p] = "p" }, function(_, x)
			if x == 1 then
				Dispatch.Guard(rt, A, function(_, v)
					return v ~= 2
				end)
			end
		end)
		stage(rt, A, p, 1)
		stage(rt, A, p, 2)
		stage(rt, A, p, 3)
		Dispatch.Run(rt)
		expect(log).toEqual({ { "A", "p", 1 }, { "A", "p", 3 } })
	end)

	it("calls, for each entry, the listener connected then", function()
		local rt = plain()
		local p = Fakes.Player()
		local A = Fakes.Member(rt, { Name = "A", Kind = "ToServer" })
		local log = {}
		local first
		first = Dispatch.Connect(rt, A, function(_p, x)
			table.insert(log, "first" .. x)
			-- Keep one listener before and after the handover so the member stays
			-- plain.
			first:Disconnect()
			Dispatch.Connect(rt, A, function(_q, y)
				table.insert(log, "second" .. y)
			end, false)
		end, false)
		stage(rt, A, p, 1)
		stage(rt, A, p, 2)
		stage(rt, A, p, 3)
		Dispatch.Run(rt)
		expect(log).toEqual({ "first1", "second2", "second3" })
		expect(A.Stats.Received).toBe(3)
	end)

	it("leaves an entry of another kind to its own handler, also for the same member", function()
		local rt = plain()
		local p = Fakes.Player()
		local A = Fakes.Member(rt, { Name = "A", Kind = "ToServer" })
		local log = {}
		heard(rt, A, log, { [p] = "p" })
		local original = Rpc.OnRequest
		local calls = {}
		Rpc.OnRequest = function(_rt, ms, _player, corr)
			table.insert(calls, { ms == A, corr })
		end
		stage(rt, A, p, 1)
		local s, at = Dispatch.StageCall(rt, A, p, 77, 1, "k", Const.Rpc.Rate)
		s[at] = 9
		stage(rt, A, p, 2)
		Dispatch.Run(rt)
		Rpc.OnRequest = original
		expect(log).toEqual({ { "A", "p", 1 }, { "A", "p", 2 } })
		expect(calls).toEqual({ { true, 77 } })
	end)

	it("a listener that raises or yields mid-run costs its own entry alone, once", function()
		local rt = plain()
		local p = Fakes.Player()
		Fakes.PlayerState(rt, p)
		local A = Fakes.Member(rt, { Name = "A", Kind = "ToServer" })
		local log = {}
		Dispatch.Connect(rt, A, function(_p, x)
			table.insert(log, "A" .. x)
			if x == 2 then
				error("boom")
			end
		end, false)
		for i = 1, 4 do
			stage(rt, A, p, i)
		end
		Dispatch.Run(rt)
		expect(table.concat(log, ",")).toBe("A1,A2,A3,A4")
		expect(#Fakes.Called("Log.Throttled")).toBe(1)
		expect(A.Stats.Received).toBe(4)

		rt = plain()
		Fakes.PlayerState(rt, p)
		local B = Fakes.Member(rt, { Name = "B", Kind = "ToServer" })
		log = {}
		local yielded
		Dispatch.Connect(rt, B, function(_p, x)
			table.insert(log, "B" .. x)
			if x == 2 then
				yielded = coroutine.running()
				coroutine.yield()
				table.insert(log, "B2-end")
			end
		end, false)
		for i = 1, 4 do
			stage(rt, B, p, i)
		end
		Dispatch.Run(rt)
		expect(table.concat(log, ",")).toBe("B1,B2,B3,B4")
		expect(coroutine.resume(yielded)).toBe(true)
		expect(table.concat(log, ",")).toBe("B1,B2,B3,B4,B2-end")
		expect(coroutine.status(yielded)).toBe("dead")
		expect(B.Stats.Received).toBe(4)
	end)
end)

describe("StageRun (a BATCH run decoded and staged in one loop)", function()
	local HEADER = 6

	-- Reserve distinct bytes for value errors and races in the fake decoder.
	local function decoder(argc: number, noted: boolean)
		return function(r, c, out, at)
			for k = 0, argc - 1 do
				local x = buffer.readu8(r.Buf, c + k)
				if x == 0xFE then
					return Const.Status.Truncated, c
				end
				r.HeapUsed += 3
				if x == 0xFF then
					r.FailStatus = Const.Status.NonFinite
					if noted then
						return Const.Status.NonFinite, c + argc
					end
				end
				out[at + k] = x
			end
			return 0, c + argc
		end
	end

	local function reader(bytes: { number })
		local b = buffer.create(#bytes)
		for i, x in bytes do
			buffer.writeu8(b, i - 1, x)
		end
		return { Buf = b, Limit = #bytes, HeapUsed = 7, FailStatus = 0, FailPath = nil, Skip = false }
	end

	for argc = 1, 3 do
		it(
			`stages each element as StageEvent would: kind, member, player, id + body bytes, {argc} argument(s)`,
			function()
				local rt = server()
				local p = Fakes.Player()
				local A = Fakes.Member(rt, { Name = "A", Kind = "ToServer" })
				local log = {}
				Dispatch.Connect(rt, A, function(player, ...)
					table.insert(log, { player == p, ... })
				end, false)
				-- Start with one entry already staged before the run.
				stage(rt, A, p, table.unpack(table.create(argc, 0)))
				local state = rt.Sched.Dispatch
				local before = state.Count
				local bytes = { 9 }
				for x = 1, 3 * argc do
					table.insert(bytes, x)
				end
				table.insert(bytes, 9)
				local r = reader(bytes)
				local done, c = Dispatch.StageRun(rt, A, p, "R", argc, 3, decoder(argc, true), r, 1, 2)
				expect({ done, c, r.HeapUsed }).toEqual({ 3, 1 + 3 * argc, 7 + 9 * argc })
				expect({ state.Count, state.Last }).toEqual({
					before + 3 * (HEADER + argc),
					before + 2 * (HEADER + argc),
				})
				-- Stage each entry separately with StageEvent for comparison.
				local twin = server()
				local T = Fakes.Member(twin, { Name = "A", Kind = "ToServer" })
				stage(twin, T, p, table.unpack(table.create(argc, 0)))
				local expected = { table.create(argc + 1, 0) }
				expected[1][1] = true
				for k = 0, 2 do
					local s, at = Dispatch.StageEvent(twin, T, p, argc, "R")
					-- Each body takes one byte per argument plus 2 bytes for the id.
					s[at - Dispatch.EventArgs + Dispatch.BytesAt] = argc + 2
					s[at - Dispatch.EventArgs + Dispatch.HeapAt] = 3 * argc -- decoded heap charge
					local call = { true }
					for j = 1, argc do
						s[at + j - 1] = k * argc + j
						call[j + 1] = k * argc + j
					end
					table.insert(expected, call)
				end
				local x, y = state.Staged, twin.Sched.Dispatch.Staged
				for i = 1, state.Count + HEADER + argc do
					expect({ i, if x[i] == A then "member" else x[i] }).toEqual({
						i,
						if y[i] == T then "member" else y[i],
					})
				end
				expect(twin.Sched.Dispatch.Count).toBe(state.Count)
				Dispatch.Run(rt)
				expect(log).toEqual(expected)
				expect({ A.Stats.Received, A.Stats.BytesIn }).toEqual({ 4, 3 * (argc + 2) })
			end
		)
	end

	for _, noted in { true, false } do
		it(
			`stops before the first element that does not decode clean (its status {if noted
				then "returned"
				else "only noted"})`,
			function()
				local rt = server()
				local p = Fakes.Player()
				local A = Fakes.Member(rt, { Name = "A", Kind = "ToServer" })
				local state = rt.Sched.Dispatch
				local r = reader({ 1, 2, 0xFF, 4, 5 })
				local done, c = Dispatch.StageRun(rt, A, p, "R", 1, 5, decoder(1, noted), r, 0, 1)
				-- Only two entries count. The reader must return to the start of the
				-- third and undo its heap charge.
				expect({ done, c, r.HeapUsed }).toEqual({ 2, 2, 7 + 6 })
				expect({ state.Count, state.Last }).toEqual({ 2 * (HEADER + 1), HEADER + 1 })
				-- A structural error on the first element must leave staging untouched.
				local r2 = reader({ 0xFE, 1 })
				local done2, c2 = Dispatch.StageRun(rt, A, p, "R", 1, 2, decoder(1, noted), r2, 0, 1)
				expect({ done2, c2, r2.HeapUsed }).toEqual({ 0, 0, 7 })
				expect({ state.Count, state.Last }).toEqual({ 2 * (HEADER + 1), HEADER + 1 })
				-- Failure on the last argument must clear even the arguments already
				-- decoded into the table.
				local r3 = reader({ 6, 7, 0xFF })
				local done3, c3 = Dispatch.StageRun(rt, A, p, "R", 3, 1, decoder(3, noted), r3, 0, 1)
				expect({ done3, c3, r3.HeapUsed }).toEqual({ 0, 0, 7 })
				for i = state.Count + 1, state.Count + HEADER + 3 do
					expect({ i, state.Staged[i] }).toEqual({ i })
				end
			end
		)
	end

	it("takes no more than it is asked for, and none at all of none", function()
		local rt = server()
		local A = Fakes.Member(rt, { Name = "A", Kind = "ToServer" })
		local r = reader({ 1, 2, 3 })
		expect({ Dispatch.StageRun(rt, A, nil, "U", 1, 0, decoder(1, true), r, 0, 1) }).toEqual({ 0, 0 })
		expect(rt.Sched.Dispatch.Count).toBe(0)
		expect({ Dispatch.StageRun(rt, A, nil, "U", 1, 2, decoder(1, true), r, 0, 1) }).toEqual({ 2, 2 })
		expect(rt.Sched.Dispatch.Count).toBe(2 * (HEADER + 1))
	end)
end)

describe("the staging table", function()
	-- Clear staging after each run to release players and values. Discard oversized
	-- tables.
	local function burst(rt, ms, p, n)
		for i = 1, n do
			stage(rt, ms, p, i, i)
		end
		local state = rt.Sched.Dispatch
		local staged, count = state.Staged, state.Count
		Dispatch.Run(rt)
		return staged, count
	end

	it("is emptied after a run of any size, and kept up to 4,096 slots", function()
		local rt = server()
		local p = Fakes.Player()
		local A = Fakes.Member(rt, { Name = "A", Kind = "ToServer", Codec = Fakes.Codec("tuple2") })
		local calls = 0
		Dispatch.Connect(rt, A, function()
			calls += 1
		end, false)
		local state = rt.Sched.Dispatch
		local first = state.Staged
		-- At 8 slots per entry these cases use 8, 248, 256, 2,048 and 4,096 slots.
		for _, n in { 1, 31, 32, 256, 512 } do
			local staged, count = burst(rt, A, p, n)
			expect({ n, count, staged == first, next(staged) }).toEqual({ n, 8 * n, true })
			expect({ n, state.Staged == first, state.Count, state.Cursor }).toEqual({ n, true, 0, 0 })
		end
		-- Above 4,096 slots the table is replaced. A suspended runner may still hold
		-- the original, so it must be empty too.
		local staged, count = burst(rt, A, p, 513)
		expect({ count, staged == first, next(staged) }).toEqual({ 4104, true })
		expect({ state.Staged == first, next(state.Staged) }).toEqual({ false })
		expect(calls).toBe(1 + 31 + 32 + 256 + 512 + 513)
	end)
end)

describe("Guards", function()
	it("run in registration order; the first false stops; LastAccepted moves only when all pass", function()
		local rt = server()
		local p = Fakes.Player()
		Fakes.PlayerState(rt, p)
		local A = Fakes.Member(rt, { Name = "Hit", Kind = "ToServer" })
		local order, contexts = {}, {}
		local delivered = {}
		local allow = true
		local marks = {}
		Dispatch.Guard(rt, A, function(player, data, ctx)
			table.insert(order, "g1")
			table.insert(contexts, { ctx.Event, ctx.Now, ctx.LastAccepted, player, data })
			-- SignetGuards uses the protected metatable to distinguish a real context
			-- from a client-supplied table.
			table.insert(marks, { getmetatable(ctx), pcall(setmetatable, ctx, nil) })
			return true
		end)
		Dispatch.Guard(rt, A, function()
			table.insert(order, "g2")
			return allow
		end)
		Dispatch.Guard(rt, A, function()
			table.insert(order, "g3")
			return true
		end)
		Dispatch.Connect(rt, A, function(_p, x)
			table.insert(delivered, x)
		end, false)
		rt.ServerTimeNow = 10
		stage(rt, A, p, 1)
		Dispatch.Run(rt)
		rt.ServerTimeNow = 11
		allow = false
		stage(rt, A, p, 2)
		Dispatch.Run(rt)
		rt.ServerTimeNow = 12
		allow = true
		stage(rt, A, p, 3)
		Dispatch.Run(rt)
		expect(table.concat(order, ",")).toBe("g1,g2,g3,g1,g2,g1,g2,g3")
		expect(delivered).toEqual({ 1, 3 })
		expect(contexts[1]).toEqual({ A.FullName, 10, 0, p, 1 })
		expect(contexts[2][3]).toBe(10)
		expect(contexts[3][3]).toBe(10)
		expect(marks[1][1]).toBe("Signet.GuardContext")
		expect(marks[1][2]).toBe(false)
		expect(A.Stats._Reasons.Guard).toBe(1)
		local strikes = Fakes.Called("Violations.Strike")
		expect(#strikes).toBe(1)
		expect(strikes[1][3]).toBe("Guard")
		expect(strikes[1][5]).toBe("Info")
	end)

	it("treats a non-boolean result as false and warns once", function()
		local rt = server()
		local A = Fakes.Member(rt, { Kind = "ToServer" })
		Dispatch.Guard(rt, A, function()
			return 1
		end)
		local calls = 0
		Dispatch.Connect(rt, A, function()
			calls += 1
		end, false)
		stage(rt, A, Fakes.Player(), 1)
		stage(rt, A, Fakes.Player(), 1)
		Dispatch.Run(rt)
		expect(calls).toBe(0)
		local warns = Fakes.Called("Log.Emit")
		expect(#warns).toBe(1)
		expect(warns[1][2]).toBe("GUARD_NOT_BOOLEAN")
	end)

	it("passes tuple arguments without a context, and GuardStrike Low strikes low", function()
		local rt = server()
		rt.Config.Server.GuardStrike = "Low"
		local A = Fakes.Member(rt, { Kind = "ToServer", Codec = Fakes.Codec("tuple2") })
		local args
		Dispatch.Guard(rt, A, function(...)
			args = table.pack(...)
			return false
		end)
		local p = Fakes.Player()
		stage(rt, A, p, 4, 5)
		Dispatch.Run(rt)
		expect(args.n).toBe(3)
		expect(args[1]).toBe(p)
		expect(args[2]).toBe(4)
		expect(args[3]).toBe(5)
		expect(Fakes.Called("Violations.Strike")[1][5]).toBe("Low")
	end)
end)

describe("queues", function()
	it("queues reliable events until the first subscriber, then delivers them in order", function()
		local rt = server()
		local p = Fakes.Player()
		local ps = Fakes.PlayerState(rt, p)
		local A = Fakes.Member(rt, { Kind = "ToServer" })
		stage(rt, A, p, 1)
		stage(rt, A, p, 2)
		Dispatch.Run(rt)
		expect(ps.PreListenerCount).toBe(2)
		local got = {}
		Dispatch.Connect(rt, A, function(_p, x)
			table.insert(got, x)
		end, false)
		expect(got).toEqual({ 1, 2 })
		expect(ps.PreListenerCount).toBe(0)
	end)

	it("is fair per player: max(4, ceil(64 / activePlayers)); an over-quota player loses its own newest", function()
		local rt = server()
		rt.Sched.ActivePlayers = 20
		local a, b = Fakes.Player(), Fakes.Player()
		Fakes.PlayerState(rt, a)
		Fakes.PlayerState(rt, b)
		local A = Fakes.Member(rt, { Kind = "ToServer" })
		for i = 1, 6 do
			stage(rt, A, a, i)
		end
		stage(rt, A, b, 100)
		Dispatch.Run(rt)
		expect(A.Stats._Reasons.PreListener).toBe(2)
		local got = {}
		Dispatch.Connect(rt, A, function(_p, x)
			table.insert(got, x)
		end, false)
		expect(got).toEqual({ 1, 2, 3, 4, 100 })
	end)

	it("never queues unreliable events", function()
		local rt = server()
		local A = Fakes.Member(rt, { Kind = "ToServer", Delivery = "Unreliable" })
		stage(rt, A, Fakes.Player(), 1)
		Dispatch.Run(rt)
		expect(A.PreQueue).toBeNil()
		expect(A.Stats._Reasons.PreListener).toBe(1)
	end)

	it("Net.Iter yields (index, player, value) and is fair per player", function()
		local rt = server()
		rt.Sched.ActivePlayers = 200
		local a, b = Fakes.Player(), Fakes.Player()
		local psA = Fakes.PlayerState(rt, a)
		local A = Fakes.Member(rt, { Kind = "ToServer" })
		Dispatch.Iter(rt, A, 1024)
		for i = 1, 10 do
			stage(rt, A, a, i)
		end
		stage(rt, A, b, 50)
		Dispatch.Run(rt)
		expect(psA.IterCount).toBe(8) -- quota of max(8, ceil(1024 / 200)) = 8
		local seen = {}
		for index, player, value in Dispatch.Iter(rt, A) do
			table.insert(seen, { index, player == a, value })
		end
		expect(#seen).toBe(9)
		expect(seen[1]).toEqual({ 1, true, 1 })
		expect(seen[9]).toEqual({ 9, false, 50 })
		expect(psA.IterCount).toBe(0)
		expect(A.Stats._Reasons.Iter).toBe(2)
	end)

	it("Wait resumes with the next event, or returns a queued one at once", function()
		local rt = server()
		local p = Fakes.Player()
		Fakes.PlayerState(rt, p)
		local A = Fakes.Member(rt, { Kind = "ToServer" })
		stage(rt, A, p, 7)
		Dispatch.Run(rt)
		local results
		local co = coroutine.create(function()
			results = table.pack(Dispatch.Wait(rt, A))
		end)
		coroutine.resume(co)
		expect(results[1]).toBe(p)
		expect(results[2]).toBe(7)
		results = nil
		co = coroutine.create(function()
			results = table.pack(Dispatch.Wait(rt, A))
		end)
		coroutine.resume(co)
		expect(results).toBeNil()
		stage(rt, A, p, 8)
		Dispatch.Run(rt)
		expect(results[2]).toBe(8)
	end)

	it("PlayerRemoving keeps a departed player's Net.Iter entries until the next drain", function()
		local rt = server()
		local a, b = Fakes.Player(), Fakes.Player()
		Fakes.PlayerState(rt, a)
		local A = Fakes.Member(rt, { Kind = "ToServer" })
		Dispatch.Iter(rt, A, 1024)
		stage(rt, A, a, 1)
		stage(rt, A, b, 2)
		Dispatch.Run(rt)
		Dispatch.PlayerRemoving(rt, a)
		expect(A.IterQueue.PerPlayer[a]).toBeNil()
		local seen = {}
		for _, player, value in Dispatch.Iter(rt, A) do
			table.insert(seen, { player, value })
		end
		expect(seen).toEqual({ { a, 1 }, { b, 2 } })
		expect(next(A.IterQueue.PerPlayer)).toBeNil()
	end)

	it("PlayerRemoving purges the player's queued entries", function()
		local rt = server()
		local a, b = Fakes.Player(), Fakes.Player()
		Fakes.PlayerState(rt, a)
		Fakes.PlayerState(rt, b)
		local A = Fakes.Member(rt, { Kind = "ToServer" })
		stage(rt, A, a, 1)
		stage(rt, A, b, 2)
		Dispatch.Run(rt)
		Dispatch.PlayerRemoving(rt, a)
		local got = {}
		Dispatch.Connect(rt, A, function(_p, x)
			table.insert(got, x)
		end, false)
		expect(got).toEqual({ 2 })
	end)

	it("holds a queued entry's bytes against its sender's MemoryCeiling until it leaves the queue", function()
		local rt = server()
		-- The fake Charge has no ceiling, so enforce one here.
		Fakes.Set("PlayerState.Charge", function(_rt, ps, bytes)
			if ps.Memory + bytes > 1000 then
				return false
			end
			ps.Memory += bytes
			return true
		end)
		local a = Fakes.Player()
		local ps = Fakes.PlayerState(rt, a)
		local A = Fakes.Member(rt, { Kind = "ToServer" })
		local B = Fakes.Member(rt, { Kind = "ToServer" })
		Dispatch.Iter(rt, B, 1024)
		local function fire(ms, x)
			local s, at = Dispatch.StageEvent(rt, ms, a, 1)
			s[at] = x
			s[at - Dispatch.EventArgs + Dispatch.BytesAt] = 300
		end
		-- Each queued entry costs 300 + 64 bytes, whether it waits for a listener or
		-- Net.Iter. A third would exceed 1,000.
		fire(A, 1)
		fire(B, 2)
		fire(B, 3)
		Dispatch.Run(rt)
		expect(ps.Memory).toBe(728)
		expect(B.Stats._Reasons.Iter).toBe(1)
		local seen = {}
		for _, _p, x in Dispatch.Iter(rt, B) do
			table.insert(seen, x)
		end
		expect(seen).toEqual({ 2 })
		expect(ps.Memory).toBe(364)
		Dispatch.Connect(rt, A, function() end, false)
		expect(ps.Memory).toBe(0)
	end)

	it("charges a queued entry the heap its values hold when that is more than its bytes", function()
		local rt = server()
		Fakes.Set("PlayerState.Charge", function(_rt, ps, bytes)
			if ps.Memory + bytes > 1000 then
				return false
			end
			ps.Memory += bytes
			return true
		end)
		local a = Fakes.Player()
		local ps = Fakes.PlayerState(rt, a)
		local A = Fakes.Member(rt, { Kind = "ToServer" })
		local B = Fakes.Member(rt, { Kind = "ToServer" })
		Dispatch.Iter(rt, B, 1024)
		local function fire(ms, x, bytes, heap)
			local s, at = Dispatch.StageEvent(rt, ms, a, 1)
			s[at] = x
			s[at - Dispatch.EventArgs + Dispatch.BytesAt] = bytes
			s[at - Dispatch.EventArgs + Dispatch.HeapAt] = heap
		end
		-- A bit-packed array can expand to 500 bytes before a listener arrives. With 64
		-- bytes per entry, that costs 564 and Net.Iter costs 300 + 64. Another 200 + 64
		-- would exceed 1,000.
		fire(A, 1, 30, 500)
		fire(B, 2, 300, 100)
		fire(B, 3, 10, 200)
		Dispatch.Run(rt)
		expect(ps.Memory).toBe(928)
		expect(B.Stats._Reasons.Iter).toBe(1)
		-- BytesIn counts wire bytes even when the heap charge is larger.
		expect(B.Stats.BytesIn).toBe(310)
		local drained = 0
		for _ in Dispatch.Iter(rt, B) do
			drained += 1
		end
		expect(drained).toBe(1)
		expect(ps.Memory).toBe(564)
		-- Removing the player refunds the entry waiting for a listener.
		Dispatch.PlayerRemoving(rt, a)
		expect(ps.Memory).toBe(0)
	end)

	it("releases only what an entry was charged, and a dropped member's queues", function()
		local rt = server()
		local ghost = Fakes.Player()
		local A = Fakes.Member(rt, { Kind = "ToServer" })
		-- A player without state cannot be charged for a queued entry.
		stage(rt, A, ghost, 1)
		Dispatch.Run(rt)
		local ghostPs = Fakes.PlayerState(rt, ghost)
		ghostPs.Memory = 200
		Dispatch.Connect(rt, A, function() end, false)
		expect(ghostPs.Memory).toBe(200)

		local a = Fakes.Player()
		local ps = Fakes.PlayerState(rt, a)
		local Pre = Fakes.Member(rt, { Kind = "ToServer" })
		local It = Fakes.Member(rt, { Kind = "ToServer" })
		Dispatch.Iter(rt, It, 1024)
		stage(rt, Pre, a, 1)
		stage(rt, It, a, 2)
		Dispatch.Run(rt)
		expect({ ps.Memory, ps.PreListenerCount, ps.IterCount }).toEqual({ 128, 1, 1 })
		Dispatch.DropMember(rt, Pre)
		Dispatch.DropMember(rt, It)
		expect({ ps.Memory, ps.PreListenerCount, ps.IterCount }).toEqual({ 0, 0, 0 })
		expect(Pre.PreQueue).toBeNil()
		local left = 0
		for _ in Dispatch.Iter(rt, It) do
			left += 1
		end
		expect(left).toBe(0)
	end)
end)

describe("debug tap", function()
	it("reports the lane each event arrived on, not the one its Delivery suggests", function()
		local rt = server()
		local p = Fakes.Player()
		Fakes.PlayerState(rt, p)
		local reliable = Fakes.Member(rt, { Name = "Rel", Kind = "ToServer" })
		local unreliable = Fakes.Member(rt, { Name = "Unrel", Kind = "ToServer", Delivery = "Unreliable" })
		Dispatch.Connect(rt, reliable, function() end, false)
		Dispatch.Connect(rt, unreliable, function() end, false)
		local seen = {}
		rt.Debug = {
			Tap = function(dir, _player, ms, lane, _bytes, value)
				table.insert(seen, { dir, ms.Record.Name, lane, value })
			end,
		}
		local function stageOn(ms, lane, value)
			local s, at = Dispatch.StageEvent(rt, ms, p, 1, lane)
			s[at] = value
		end
		stageOn(reliable, "R", 1)
		stageOn(reliable, "B", 2) -- FireAll copy on the broadcast lane
		stageOn(unreliable, "U", 3)
		stageOn(unreliable, "V", 4)
		stage(rt, reliable, p, 5)
		Dispatch.Run(rt)
		expect(seen).toEqual({
			{ "In", "Rel", "R", 1 },
			{ "In", "Rel", "B", 2 },
			{ "In", "Unrel", "U", 3 },
			{ "In", "Unrel", "V", 4 },
			{ "In", "Rel", "R", 5 },
		})
	end)
end)
