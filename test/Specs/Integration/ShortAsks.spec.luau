--!nonstrict
-- Rpc.Invoke's ask and Session/Client's answer handle simple calls directly. These
-- cases check when the client falls back to the general path. PlainCalls.spec compares
-- whole games through both paths.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local Signet = ReplicatedStorage.Packages.Signet
local Stream = require(Signet.Sched.Stream)
local Dispatch = require(Signet.Sched.Dispatch)
local ServerSession = require(Signet.Session.Server)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local OPEN = { PerSecond = 600, Burst = 600 }
local turning: (() -> ())? = nil -- action inside Turned's converter
local Bundle = Net.Define("ShortAsks", {
	Echo = Net.Call(t.U8, t.U8, { RateLimit = OPEN }),
	Few = Net.Call(t.U8, t.U8, { InFlight = 2 }),
	Dear = Net.Call(t.U8, t.U8, { RateLimit = { PerSecond = 5, Burst = 5 }, InFlight = 16 }),
	Nothing = Net.Call(t.None, t.None),
	Look = Net.Call(t.Struct({ id = t.U8, name = t.String(20) }), t.U8, { RateLimit = OPEN }),
	Name = Net.Call(t.String(20), t.U8, { RateLimit = OPEN }),
	Long = Net.Call(t.String(400), t.U16),
	Pair = Net.CallArgs(function(_a: number, _b: number): number
		return 0
	end)(t.U16, t.U8, t.U8),
	Once = Net.Call(t.U8, t.U8, { Idempotent = true }),
	Turned = Net.Call(
		t.Wrap(t.U8, function(v: number): number
			if turning ~= nil then
				turning()
			end
			return v + 1
		end, function(v: number): number
			return v - 1
		end),
		t.U8
	),
	Part = Net.Call(t.U8, t.Instance.Folder),
	Slow = Net.Call(t.U8, t.U8, { Timeout = 1 }),
	Say = Net.Call(t.U8, t.String(255), { RateLimit = OPEN }),
	Heavy = Net.Call(t.U8, t.U8, { Cost = 3, RateLimit = OPEN }),
	Tap = Net.ToServer(t.U8, { RateLimit = OPEN }),
	Note = Net.ToClient(t.U8),
}, { Audience = "Everyone" })
local Granted = Net.Define("ShortAsksGranted", { Peek = Net.Call(t.U8, t.U8) }, { Audience = "Granted" })

local track = Harness.Tracker()
local request, stageReply = Stream.AppendRequest, Dispatch.StageReply
afterEach(function()
	Stream.AppendRequest, Dispatch.StageReply = request, stageReply
	turning = nil
	track.Cleanup()
end)

-- Asked counts direct requests and Parsed counts replies read by the parser.
local function world(options: any?)
	local all = table.clone(options or {})
	all.Defines = { Granted }
	local sim = track.Loopback(Bundle, all)
	local alice = sim.Players[1]
	local w: any = { Sim = sim, S = sim.Server, C = sim.As(alice), Alice = alice, Rt = Harness.Client(sim, alice) }
	w.Asked, w.Parsed, w.Pings = 0, 0, 0
	Stream.AppendRequest = function(...)
		local bytes = request(...)
		w.Asked += if bytes ~= nil then 1 else 0
		return bytes
	end
	Dispatch.StageReply = function(...)
		w.Parsed += 1
		return stageReply(...)
	end
	local host = w.Rt.Host
	local ping = host.Ping
	host.Ping = function(player)
		w.Pings += 1
		return if w.Ping ~= nil then w.Ping else ping(player)
	end
	local handles = {}
	function w.Handle(name: string, handler: any)
		if handles[name] ~= nil then
			handles[name]:Disconnect()
		end
		handles[name] = w.S[name].Handle(handler)
	end
	local plain =
		{ "Echo", "Few", "Dear", "Name", "Look", "Long", "Once", "Turned", "Slow", "Part", "Nothing", "Heavy" }
	for _, name in plain do
		w.Handle(name, function(_player, v)
			if name == "Look" then
				return v.id
			elseif type(v) == "string" then
				return #v
			end
			return v
		end)
	end
	w.Handle("Pair", function(_player, a, b)
		return a * 256 + b
	end)
	w.Handle("Say", function(_player, v)
		return string.rep("s", v)
	end)
	function w.Try(name: string, ...): () -> any
		local args, result = table.pack(...), nil
		sim.Spawn(function()
			result = w.C[name].Try(table.unpack(args, 1, args.n))
		end)
		return function()
			return if result == nil then "waits" elseif result.Ok then result.Value else result.Error
		end
	end
	-- Return the call result and whether the client sent the request and read the reply
	-- directly.
	function w.Once(name: string, ...): (any, boolean, boolean)
		local asked, parsed = w.Asked, w.Parsed
		local got = w.Try(name, ...)
		sim.Step(4)
		return got(), w.Asked > asked, w.Parsed == parsed
	end
	return w
end

for _, mode in Harness.Modes do
	describe(`A client's short call (Mode {mode})`, function()
		it("follows one that went the long way", function()
			local w = world({ Mode = mode })
			expect({ w.Once("Echo", 1) }).toEqual({ 1, false, true })
			expect({ w.Once("Echo", 2) }).toEqual({ 2, true, true })
			w.Once("Look", { id = 4, name = "" })
			expect({ w.Once("Look", { id = 5, name = "five" }) }).toEqual({ 5, true, true })
			w.Once("Nothing")
			expect({ select(2, w.Once("Nothing")) }).toEqual({ true, true })
			w.Once("Say", 1)
			-- Cover lengths encoded in one byte and in two, including a second byte
			-- that needs more than one bit.
			for _, n in { 62, 63, 90, 126, 127, 200 } do
				expect({ w.Once("Say", n) }).toEqual({ string.rep("s", n), true, true })
			end
		end)

		it("needs a number below 128 that is free", function()
			local w = world({ Mode = mode })
			w.Once("Echo", 1)
			table.clear(w.Rt.Client._Free)
			for i = 2, 4 do
				-- The reply also needs the parser when no short call number is free.
				expect({ w.Once("Echo", i) }).toEqual({ i, false, false })
			end
		end)

		it("keeps its place among the client's events", function()
			local w = world({ Mode = mode })
			local heard = {}
			w.S.Tap.On(function(_player, v)
				table.insert(heard, v)
			end)
			w.Handle("Echo", function(_player, v)
				table.insert(heard, `call {v}`)
				return v
			end)
			w.C.Tap.Fire(1)
			w.Once("Echo", 1)
			table.clear(heard)
			local asked = w.Asked
			w.C.Tap.Fire(1)
			w.C.Tap.Fire(2)
			w.Try("Echo", 3)
			w.C.Tap.Fire(4)
			w.Try("Echo", 5)
			w.C.Tap.Fire(6)
			w.C.Tap.Fire(7)
			w.C.Tap.Fire(8)
			w.Sim.Step(4)
			expect(heard).toEqual({ 1, 2, "call 3", 4, "call 5", 6, 7, 8 })
			expect(w.Asked - asked).toBe(2)
		end)

		it("made while another value is encoded goes the long way", function()
			local w = world({ Mode = mode })
			w.Once("Echo", 1)
			local asked, inner = w.Asked, nil
			turning = function()
				turning = nil
				inner = w.Try("Echo", 9)
			end
			expect((w.Once("Turned", 7))).toBe(7)
			expect({ inner(), w.Asked - asked } :: { any }).toEqual({ 9, 0 })
		end)

		it("raises where it could not wait, as the long way does", function()
			local w = world({ Mode = mode })
			local function said(): string
				local ok, why
				w.Sim.Spawn(function()
					-- A sort comparator cannot yield.
					table.sort({ 2, 1 }, function()
						ok, why = pcall(w.C.Echo.Invoke, 2)
						return false
					end)
				end)
				expect(ok).toBe(false)
				return tostring(why)
			end
			local first = said()
			w.Once("Echo", 1)
			local asked = w.Asked
			expect(said()).toBe(first)
			expect({ w.Asked - asked, w.Rt.Client._RpcCount }).toEqual({ 0, 0 })
		end)

		it("pays its Cost, and ends with the events that the session may send", function()
			local w = world({ Mode = mode })
			w.Once("Heavy", 1)
			local events = w.Rt.Client.Mirror.Events
			events.Tokens, events.Last, events.Rate, events.Cap = 10, w.Rt.Clock.Now(), 5, 10
			local asked, all = w.Asked, {}
			for i = 1, 4 do
				all[i] = w.Try("Heavy", i)
			end
			expect(events.Tokens).toBeCloseTo(1, 6)
			expect({ w.Asked - asked, all[3](), all[4]() } :: { any }).toEqual({ 3, "waits", "RateLimited" })
			w.Sim.Step(4)
			expect({ all[1](), all[2](), all[3]() }).toEqual({ 1, 2, 3 })
			expect(#w.Sim.Violations(w.Alice)).toBe(0)
		end)

		it("is none of one with options, a key, two arguments, a converter, a lone text or a long request", function()
			local w = world({ Mode = mode })
			local function long(got: any, asked: boolean): (any, boolean)
				-- A PHASE before the reply sends both records through the parser.
				return got, asked
			end
			for _ = 1, 3 do
				expect({ long(w.Once("Echo", 1, { Timeout = 3 })) }).toEqual({ 1, false })
				expect({ long(w.Once("Once", 1, { Key = "a" })) }).toEqual({ 1, false })
				expect({ long(w.Once("Pair", 1, 2)) }).toEqual({ 258, false })
				expect({ long(w.Once("Turned", 7)) }).toEqual({ 7, false })
				expect({ long(w.Once("Name", "four")) }).toEqual({ 4, false })
				expect({ long(w.Once("Long", string.rep("x", 300))) }).toEqual({ 300, false })
			end
		end)

		it("raises for a value that does not fit as the long way does, and spends no token", function()
			local w = world({ Mode = mode })
			local function said(name: string, value: any): string
				local ok, why
				w.Sim.Spawn(function()
					ok, why = pcall(w.C[name].Invoke, value)
				end)
				expect(ok).toBe(false)
				return tostring(why)
			end
			local cases = {
				{ "Echo", "x" },
				{ "Echo", -1 },
				{ "Echo", 256 },
				{ "Echo", 1.5 },
				{ "Echo", 0 / 0 },
				{ "Echo", nil },
				{ "Echo", {} },
				{ "Look", 5 },
				{ "Look", {} },
				{ "Look", { id = 1 } },
				{ "Look", { id = "1", name = "a" } },
				{ "Look", { id = 300, name = "a" } },
				{ "Look", { id = 1, name = 5 } },
				{ "Look", { id = 1, name = string.rep("x", 21) } },
				{ "Look", { id = 1, name = "\255" } },
				{ "Name", 5 },
				{ "Name", string.rep("x", 21) },
				{ "Name", "\255" },
				{ "Nothing", 5 },
				{ "Once", 1 }, -- missing Key
			}
			local first = {}
			for i, case in cases do
				first[i] = said(case[1], case[2])
			end
			w.Once("Echo", 1)
			w.Once("Look", { id = 1, name = "a" })
			w.Once("Name", "a")
			w.Once("Nothing")
			w.Once("Once", 1, { Key = "a" })
			local asked = w.Asked
			for i, case in cases do
				expect(said(case[1], case[2])).toBe(first[i])
			end
			expect(w.Asked).toBe(asked)
			local cs = w.Rt.Client
			expect({ cs._RpcCount, next(cs.RpcOut) } :: { any }).toEqual({ 0 })
			expect({ w.Once("Echo", 9) }).toEqual({ 9, true, true })
		end)

		it("takes a struct with a metatable the long way", function()
			local w = world({ Mode = mode })
			w.Once("Look", { id = 1, name = "a" })
			local asked = w.Asked
			local value = setmetatable({ name = "a" }, { __index = { id = 8 } })
			local got = w.Try("Look", value)
			w.Sim.Step(4)
			expect({ got(), w.Asked - asked }).toEqual({ 8, 0 })
		end)

		it("ends with its limits: calls in flight, tokens", function()
			local w = world({ Mode = mode })
			w.Once("Few", 1)
			local all = { w.Try("Few", 1), w.Try("Few", 2), w.Try("Few", 3) }
			expect({ all[1](), all[2](), all[3]() }).toEqual({ "waits", "waits", "Busy" })
			expect(w.Asked).toBe(2)
			w.Sim.Step(4)
			expect({ all[1](), all[2](), all[3]() }).toEqual({ 1, 2, "Busy" })
			w.Once("Dear", 1)
			w.Sim.Run(2)
			local out = {}
			for i = 1, 8 do
				out[i] = w.Try("Dear", i)
			end
			w.Sim.Step(4)
			for i = 1, 8 do
				out[i] = out[i]()
			end
			expect(table.concat(out, " ")).toBe("1 2 3 4 5 RateLimited RateLimited RateLimited")
			w.Sim.Run(0.5)
			expect({ w.Once("Dear", 1) }).toEqual({ 1, true, true })
			expect(#w.Sim.Violations(w.Alice)).toBe(0)
		end)

		it("counts every call in flight against the session's limit", function()
			local w = world({ Mode = mode, Config = { Server = { Limits = { RpcInFlightTotal = 3 } } } })
			w.Once("Echo", 1)
			w.Once("Slow", 1)
			local all = { w.Try("Slow", 1), w.Try("Echo", 2), w.Try("Slow", 3), w.Try("Echo", 4) }
			expect({ all[3](), all[4]() }).toEqual({ "waits", "Busy" })
			w.Sim.Step(4)
			expect({ all[1](), all[2](), all[3](), all[4]() }).toEqual({ 1, 2, 3, "Busy" })
		end)

		it("ends with a hook on the client's sends, and with a revoked grant", function()
			local w = world({ Mode = mode })
			w.Once("Echo", 1)
			local hook = w.Sim.ClientNet(w.Alice).Use({ Name = "Out", Outbound = function() end })
			expect({ w.Once("Echo", 2) }).toEqual({ 2, false, true })
			hook:Disconnect()
			w.Once("Echo", 3)
			expect({ w.Once("Echo", 4) }).toEqual({ 4, true, true })
			local server = w.Sim.ServerNet.Server
			w.Sim.ServerOf(Granted).Peek.Handle(function(_player, v)
				return v
			end)
			local Peek = w.Sim.AsOf(Granted, w.Alice).Peek
			local function peek(): any
				local result
				w.Sim.Spawn(function()
					result = Peek.Try(6)
				end)
				w.Sim.Step(6)
				return if result == nil then "waits" elseif result.Ok then result.Value else result.Error
			end
			server.Grant(w.Alice, "ShortAsksGranted")
			w.Sim.Step(6)
			expect({ peek(), peek() }).toEqual({ 6, 6 })
			server.Revoke(w.Alice, "ShortAsksGranted")
			w.Sim.Step(6)
			local asked = w.Asked
			expect({ peek(), w.Asked - asked }).toEqual({ "Rejected", 0 })
			server.Grant(w.Alice, "ShortAsksGranted")
			w.Sim.Step(6)
			expect({ peek(), peek() }).toEqual({ 6, 6 })
		end)

		it("goes under new keys with their numbers", function()
			local w = world({ Mode = mode })
			w.Once("Echo", 1)
			for i = 1, 3 do
				local session = Harness.Session(w.Sim, w.Alice)
				local generation = session.Generation
				local open = w.Try("Echo", 50 + i)
				ServerSession.Rehello(Harness.Server(w.Sim), session, 2)
				Harness.StepUntil(w.Sim, function()
					return Harness.Ready(w.Sim, w.Alice) and session.Generation > generation
				end, 1200, "Ready after the re-key")
				w.Sim.Run(0.5)
				expect(open()).never.toBe("waits")
				expect({ w.Once("Echo", i) }).toEqual({ i, false, true })
				expect({ w.Once("Echo", i + 10) }).toEqual({ i + 10, true, true })
			end
			expect(#w.Sim.Violations(w.Alice)).toBe(0)
		end)

		it("asks for the ping at most once a second", function()
			local w = world({ Mode = mode })
			w.Once("Echo", 1)
			w.Sim.Run(2)
			local cs = w.Rt.Client
			local function allowed(...): number
				w.Try("Echo", 1, ...)
				local _, pending = next(cs.RpcOut)
				local left = pending.Deadline - w.Rt.Clock.Now()
				w.Sim.Step(4)
				return left
			end
			w.Ping, w.Pings = 0.2, 0
			local short = allowed()
			expect(w.Pings).toBe(1)
			-- The general path checks the ping on every call.
			expect(allowed({ Timeout = 10 })).toBeCloseTo(short, 6)
			w.Ping = 0.6
			expect(allowed()).toBeCloseTo(short, 6)
			expect(w.Pings).toBe(2)
			w.Sim.Run(1)
			expect(allowed() - short).toBeCloseTo(0.8, 6)
			expect(allowed({ Timeout = 10 }) - short).toBeCloseTo(0.8, 6)
			expect(w.Pings).toBe(4)
		end)
	end)

	describe(`An answer (Mode {mode})`, function()
		it("is the parser's with an Instance, after a failure, too late, or cancelled", function()
			local w = world({ Mode = mode })
			w.Once("Echo", 1)
			local folder = Instance.new("Folder")
			w.Handle("Part", function()
				return folder
			end)
			local part, _, short = w.Once("Part", 1)
			expect({ part == folder, short }).toEqual({ true, false })
			w.Handle("Few", function()
				error("no")
			end)
			expect({ w.Once("Few", 1) }).toEqual({ "HandlerError", false, false })
			local go
			w.Handle("Slow", function(_player, v)
				go = coroutine.running()
				coroutine.yield()
				return v
			end)
			local late = w.Try("Slow", 5)
			w.Sim.Run(3)
			expect(late()).toBe("Timeout")
			coroutine.resume(go)
			w.Sim.Step(4)
			local token = Net.CancelToken()
			local cancelled = w.Try("Slow", 6, { Cancel = token })
			w.Sim.Step(4)
			token:Cancel()
			coroutine.resume(go)
			w.Sim.Step(4)
			expect(cancelled()).toBe("Cancelled")
			expect({ w.Once("Echo", 7) }).toEqual({ 7, true, true })
			expect({ w.Rt.Client._RpcCount, next(w.Rt.Client.RpcOut) } :: { any }).toEqual({ 0 })
		end)

		it("is its own call's, however alike the numbers begin", function()
			local w = world({ Mode = mode })
			w.Once("Echo", 1)
			local cs = w.Rt.Client
			local go
			w.Handle("Slow", function(_player, v)
				go = coroutine.running()
				coroutine.yield()
				return v
			end)
			local free = table.clone(cs._Free)
			table.clear(cs._Free)
			cs.NextCorr = 129
			local slow = w.Try("Slow", 5) -- call 130 encodes as 82 01 in hex
			cs.NextCorr = 257
			local other = w.Try("Echo", 6) -- call 258 encodes as 82 02 in hex
			expect({ cs.RpcOut[130] ~= nil, cs.RpcOut[258] ~= nil }).toEqual({ true, true })
			w.Sim.Step(4)
			expect({ slow(), other() }).toEqual({ "waits", 6 })
			coroutine.resume(go)
			w.Sim.Step(4)
			expect(slow()).toBe(5)
			table.move(free, 1, #free, 1, cs._Free)
			expect({ w.Once("Echo", 7) }).toEqual({ 7, true, true })
		end)

		it("keeps its place among the frame's events, whoever reads them", function()
			for _, folderToo in { false, true } do
				local w = world({ Mode = mode })
				w.Once("Echo", 1)
				local heard = {}
				w.C.Note.On(function(v)
					table.insert(heard, v)
				end)
				w.Handle("Few", function(player, v)
					w.S.Note.Fire(player, v)
					return v
				end)
				if folderToo then
					w.Handle("Part", function(player, v)
						w.S.Note.Fire(player, v)
						return Instance.new("Folder")
					end)
				end
				local function ask(name: string, v: number)
					w.Sim.Spawn(function()
						local result = w.C[name].Try(v)
						table.insert(heard, if result.Ok then `got {v}` else result.Error)
						if v == 1 then
							w.C.Few.Try(4)
							table.insert(heard, "got 4")
						end
					end)
				end
				ask("Few", 1)
				ask(if folderToo then "Part" else "Echo", 2)
				ask("Few", 3)
				w.Sim.Step(8)
				local middle = if folderToo then "2 got 2" else "got 2"
				expect(table.concat(heard, " ")).toBe(`1 got 1 {middle} 3 got 3 4 got 4`)
			end
		end)

		it("comes to a call made at once at the join", function()
			local sim = track.Loopback(Bundle, { Mode = mode, Manual = true })
			local alice = sim.Players[1]
			sim.Server.Echo.Handle(function(_player, v)
				return v
			end)
			local got = {}
			for i = 1, 3 do
				sim.Spawn(function()
					local result = sim.As(alice).Echo.Try(i)
					got[i] = if result.Ok then result.Value else result.Error
				end)
			end
			sim.Run(3)
			expect(got).toEqual({ 1, 2, 3 })
			expect(#sim.Violations(alice)).toBe(0)
		end)
	end)
end
