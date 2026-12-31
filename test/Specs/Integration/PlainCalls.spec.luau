--!nonstrict
-- Rpc.Plain lets the gate serve a request that needs only its handler. Rpc.Invoke's ask
-- reuses the client's previous lookup and Session/Client's answer skips the parser.
-- Replay each game through the general paths and compare handlers, callers, frames,
-- logs and counters.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local Signet = ReplicatedStorage.Packages.Signet
local Armed = require(Signet.Sched.Armed)
local Runtime = Harness.Internal.Runtime
local Rpc = require(Signet.Rpc.Rpc)
local Stream = require(Signet.Sched.Stream)
local Dispatch = require(Signet.Sched.Dispatch)
local Wake = require(Signet.Sched.Wake)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local Bundle = Net.Define("PlainCalls", {
	Echo = Net.Call(t.U8, t.U8, { InFlight = 3 }),
	Nothing = Net.Call(t.None, t.None),
	Sum = Net.CallArgs(function(_a: number, _b: number, _c: number): number
		return 0
	end)(t.U16, t.U8, t.U8, t.U8),
	One = Net.CallArgs(function(_a: number): boolean
		return true
	end)(t.Bool, t.U8),
	Look = Net.Call(
		t.Struct({ id = t.U8, deep = t.Bool }),
		t.Struct({ ok = t.Bool, n = t.U16, at = t.Struct({ x = t.U8, y = t.U8 }) })
	),
	Text = Net.Call(t.U8, t.String(100)),
	Word = Net.Call(t.U8, t.String(10)),
	Row = Net.Call(t.U8, t.Array(t.U16, 60)),
	Full = Net.Call(
		t.U8,
		t.Struct({ a = t.F64, b = t.F64, c = t.F64, d = t.F64, e = t.F64, f = t.F64, g = t.F64, h = t.U32 })
	),
	Over = Net.Call(
		t.U8,
		t.Struct({ a = t.F64, b = t.F64, c = t.F64, d = t.F64, e = t.F64, f = t.F64, g = t.F64, h = t.F64 })
	),
	Spot = Net.Call(t.U8, t.Vector3()),
	Held = Net.Call(t.U8, t.U8, { Timeout = 1, InFlight = 4 }),
	Cut = Net.Call(t.U8, t.U8, { Timeout = 1, CancelOnTimeout = true }),
	Once = Net.Call(t.U8, t.U8, { Idempotent = true }),
	Metered = Net.Call(t.U8, t.U8, { HandlerCpu = { PerSecond = 0.5, Burst = 0.5 } }),
	Rated = Net.Call(t.U8, t.U8, { RateLimit = { PerSecond = 5, Burst = 5 } }),
	Ask = Net.CallClient(t.U8, t.U8, { Timeout = 1 }),
	Say = Net.ToServer(t.U8),
	Note = Net.ToClient(t.U16),
	Loose = Net.ToClient(t.U8, { Delivery = "Unreliable" }),
	Gold = Net.Value(t.U16),
})

local converting: thread? = nil -- Odd's converter while it waits
local function some(v: any): nil
	if v == nil then
		error("nothing given")
	end
	return nil
end
local Edges = Net.Define("PlainEdges", {
	Odd = Net.Call(
		t.U8,
		t.Wrap(t.U8, function(v: number): number
			if v == 2 then
				converting = coroutine.running()
				coroutine.yield()
			end
			return v
		end, function(v: number): number
			return v
		end),
		{ Timeout = 2 }
	),
	-- These wrappers send no bytes but still reject some values.
	Give = Net.Call(
		t.Wrap(t.None, some, function()
			return 7
		end),
		t.U8
	),
	Take = Net.Call(
		t.U8,
		t.Wrap(t.None, some, function()
			return 7
		end)
	),
	Part = Net.Call(t.U8, t.Instance.Folder),
})
local members = Harness.Internal.BundleRecord(Bundle).ByPath

local track = Harness.Tracker()
local plain, left, request, stageReply = Rpc.Plain, Rpc.Left, Stream.AppendRequest, Dispatch.StageReply
local rise = Wake.Rise
local function restore()
	Rpc.Plain, Rpc.Left, Stream.AppendRequest, Dispatch.StageReply = plain, left, request, stageReply
	Wake.Rise = rise
end
afterEach(function()
	restore()
	track.Cleanup()
end)

-- Substitute Rpc.OnRequest where the gate normally calls Rpc.Plain.
local function general()
	Rpc.Plain = function(rt, ms, _plan, player, _ps, _session, corr, staged, from, to)
		Rpc.OnRequest(rt, ms, player, corr, nil, 0, staged, from, to - from + 1, nil, nil)
	end
	Rpc.Left = function() end
end

local function counted(): () -> number
	local n = 0
	Rpc.Plain = function(...)
		n += 1
		return plain(...)
	end
	return function()
		return n
	end
end

local function shown(v: any): string
	if type(v) == "table" then
		local keys = {}
		for k in v do
			table.insert(keys, tostring(k))
		end
		table.sort(keys)
		for i, k in keys do
			keys[i] = `{k}={shown(v[k])}`
		end
		return `\{{table.concat(keys, " ")}}`
	end
	return if typeof(v) == "Vector3" then `{v.X},{v.Y},{v.Z}` else tostring(v)
end

type World = { [string]: any }

-- To simulate a live server, run listeners on the gate's thread outside the simulation
-- threads.
local function world(seed: number?, mode: string?, players: number?, bundle: any?): World
	local sim = track.Loopback(bundle or Bundle, {
		Players = players or 1,
		Seed = seed or 1,
		Mode = mode or "Integrity",
		Config = { Server = { Policy = "Report" } },
	})
	local srt = Harness.Server(sim)
	srt.Studio = false
	Armed.Bump(srt)
	local w: World = { Sim = sim, Rt = srt, S = sim.Server, Alice = sim.Players[1] }
	w.C, w.Ps = sim.As(w.Alice), srt.PlayerStates[w.Alice]
	function w.Wait(seconds: number)
		local co = coroutine.running()
		srt.Scheduler.Delay(seconds, function()
			-- As in a live game, an error after a wait ends only the handler's own
			-- thread.
			if coroutine.status(co) == "suspended" then
				coroutine.resume(co)
			end
		end)
		coroutine.yield()
	end
	-- Run Try on a separate thread and return a function that reads its result.
	function w.Try(name: string, ...): () -> any
		local args, result = table.pack(...), nil
		sim.Spawn(function()
			result = w.C[name].Try(table.unpack(args, 1, args.n))
		end)
		return function()
			return result
		end
	end
	function w.Member(name: string): any
		return Runtime.Member(srt, Harness.Internal.BundleRecord(bundle or Bundle).ByPath[name])
	end
	function w.Plan(name: string): any
		return w.Member(name)._Plain
	end
	return w
end

local OPS = {
	"Echo",
	"Echo",
	"Nothing",
	"Sum",
	"One",
	"Look",
	"Text",
	"Word",
	"Row",
	"Spot",
	"Held",
	"Cut",
	"Once",
	"Metered",
	"Rated",
}

-- Force the client to send every request through Stream.AppendCall and parse every R
-- frame.
local function generalClient(sim: any)
	Stream.AppendRequest = function()
		return nil
	end
	for _, p in sim.Players do
		local crt = Harness.Client(sim, p)
		for _, slot in sim._MockNet.Conns[p].Listeners.R do
			local fn = slot.Fn
			slot.Fn = function(...)
				-- Sampling DecodeMs forces the frame through the parser.
				crt._Ways[6] = 1
				return fn(...)
			end
		end
	end
end

-- Frames from different players can arrive in either order. Log each player's frames
-- separately and use the empty string for entries without a player.
type Log = { [string]: { string } }

-- The long argument selects which realm takes the general path. Count requests served
-- by the gate, requests sent directly by a client and replies read by its parser.
type Counts = { Served: number, Asked: number, Parsed: number }

local function game1(seed: number, mode: string, long: "Server" | "Client" | nil): (Log, Counts)
	restore()
	-- A call that takes the long way has a deadline and so moves the server's periodic
	-- check to another Heartbeat. A send after that check waits a frame longer than
	-- others. Let every send of the server wait so that both ways can be compared.
	Wake.Rise = function(rt)
		if rt.Realm == "Server" then
			rt.Sched.Air[Stream.Air.RESTING] = false
		else
			rise(rt)
		end
	end
	local counts: Counts = { Served = 0, Asked = 0, Parsed = 0 }
	if long == "Server" then
		general()
	end
	local served = if long ~= "Server"
		then counted()
		else function()
			return 0
		end
	local w = world(seed, mode, 2)
	local sim, srt, S = w.Sim, w.Rt, w.S
	Stream.AppendRequest = function(...)
		local bytes = request(...)
		counts.Asked += if bytes ~= nil then 1 else 0
		return bytes
	end
	Dispatch.StageReply = function(...)
		counts.Parsed += 1
		return stageReply(...)
	end
	if long == "Client" then
		generalClient(sim)
	end
	local rng, hrng = Random.new(seed), Random.new(seed + 1000)
	local log: Log = { [""] = {} }
	for _, p in sim.Players do
		log[p.Name] = {}
	end
	local step = 0
	local function note(who: any, ...)
		local parts = table.pack(...)
		for i = 1, parts.n do
			parts[i] = shown(parts[i])
		end
		table.insert(log[if who == "" then "" else who.Name], `{step} {table.concat(parts, " ")}`)
	end
	local logs = Harness.Logs()
	local function hexOf(frame: buffer): string
		local hex = {}
		for i = 0, buffer.len(frame) - 1 do
			hex[i + 1] = string.format("%02x", buffer.readu8(frame, i))
		end
		return table.concat(hex)
	end
	local transport = srt.Transport
	local fireClient = transport.FireClient
	transport.FireClient = function(lane, p, frame, ...)
		note(p, "out", lane, hexOf(frame))
		return fireClient(lane, p, frame, ...)
	end
	for _, p in sim.Players do
		local up = Harness.Client(sim, p).Transport
		local fireServer = up.FireServer
		up.FireServer = function(lane, frame, ...)
			note(p, "up", lane, hexOf(frame))
			return fireServer(lane, frame, ...)
		end
	end
	local function act(name: string, p, ...)
		local ps = srt.PlayerStates[p]
		note(p, name, ps and ps.RpcInFlight, ps and ps.Zombies, ...)
		-- Only Held and Cut may wait because a handler that waits loses the direct path
		-- on later calls.
		local roll = hrng:NextInteger(1, if name == "Held" or name == "Cut" then 60 else 120)
		if roll >= 14 and name ~= "Held" and name ~= "Cut" then
			return
		end
		if roll == 1 then
			error(`no {name}`)
		elseif roll == 2 then
			error({ Code = 5 })
		elseif roll == 3 then
			error(nil)
		elseif roll <= 6 then
			for _ = 1, roll - 3 do
				S.Note.Fire(p, hrng:NextInteger(0, 999))
			end
		elseif roll <= 8 then
			S.Note.FireAll(hrng:NextInteger(0, 999))
		elseif roll <= 10 then
			S.Gold.SetFor(p, hrng:NextInteger(0, 999))
		elseif roll == 11 then
			S.Loose.Fire(p, 7)
		elseif roll == 12 then
			sim.ServerNet.Flush()
		elseif roll == 13 then
			for _, other in sim.Players do
				S.Note.Fire(other, 77)
			end
		elseif roll == 14 then
			local r = S.Ask.Try(p, 9)
			note(p, name, "asked", r.Ok, if r.Ok then r.Value else r.Error)
		elseif roll <= 18 then
			w.Wait(if roll == 15 then hrng:NextNumber(0, 1.6) else hrng:NextNumber(0, 0.1))
			note(p, name, "woke")
			if roll == 18 then
				error(`late {name}`)
			end
		end
	end
	local function give(good: any): any
		local roll = hrng:NextInteger(1, 90)
		if roll > 10 then
			return good
		end
		-- Roll 10 falls beyond the nine entries and returns nil.
		return ({ "x", -1, 256, 1.5, 0 / 0, math.huge, {}, setmetatable({}, {}), true } :: { any })[roll]
	end
	local answers: { [string]: (any) -> any } = {
		Echo = function(v)
			return give(v)
		end,
		Nothing = function()
			return if hrng:NextInteger(1, 9) == 1 then 5 else nil
		end,
		Sum = function(a, b, c)
			return give(a + b + c)
		end,
		One = function(a)
			return give(a > 100)
		end,
		Look = function(v)
			local out: any = { ok = v.deep, n = v.id * 3, at = { x = v.id, y = 1 } }
			local roll = hrng:NextInteger(1, 60)
			if roll == 1 then
				out.n = nil
			elseif roll == 2 then
				out.at = nil
			elseif roll == 3 then
				out.at.x = "no"
			elseif roll == 4 then
				setmetatable(out, { __index = {} })
			elseif roll == 5 then
				setmetatable(out.at, { __index = {} })
			elseif roll == 6 then
				out.extra = 1
			end
			return give(out)
		end,
		Text = function(v)
			return give(string.rep("a", v % 101))
		end,
		Word = function(v)
			return give(string.rep("b", v % 11))
		end,
		Row = function(v)
			return give(table.create(v % 61, v))
		end,
		Spot = function(v)
			return give(if v == 3 then vector.create(0 / 0, 1, 2) else vector.create(v, 1, 2))
		end,
	}
	local handles, guards = {}, {}
	-- Vary the handler's arity. A third parameter can be a context or an argument, and
	-- a variadic handler can take either.
	local function handle(name: string, shape: number)
		local answer = answers[name] or answers.Echo
		if name == "Sum" then
			handles[name] = S.Sum.Handle(if shape == 3
				then function(p, ...)
					act(name, p, ...)
					return answer(...)
				end
				else function(p, a, b, c)
					act(name, p, a, b, c)
					return answer(a, b, c)
				end)
		elseif shape == 1 then
			handles[name] = S[name].Handle(function(p, v)
				act(name, p, v)
				return answer(v)
			end)
		elseif shape == 2 then
			handles[name] = S[name].Handle(function(p, v, context)
				act(name, p, v, context ~= nil and context.Cancelled)
				return answer(v)
			end)
		else
			handles[name] = S[name].Handle(function(...)
				local p, v = ...
				act(name, p, v, select("#", ...))
				return answer(v)
			end)
		end
	end
	for name in members do
		if members[name].Kind == "Call" and name ~= "Ask" then
			handle(name, 1)
		end
	end
	S.Say.On(function(p, v)
		act("Say", p, v)
	end)
	for _, p in sim.Players do
		local C = sim.As(p)
		C.Ask.Handle(function(v)
			return v + 1
		end)
		C.Note.On(function(v)
			note(p, "note", v)
		end)
		C.Loose.On(function(v)
			note(p, "loose", v)
		end)
		C.Gold.Observe(function(v)
			note(p, "gold", v)
		end)
	end
	sim.Step(20)
	local id = 0
	for _ = 1, 260 do
		step += 1
		local change = rng:NextInteger(1, 60)
		local name = OPS[rng:NextInteger(1, #OPS)]
		if step % 26 == 0 then
			name = if step % 52 == 0 then "Held" else "Cut"
			change = 2
		end
		if change <= 3 and handles[name] ~= nil then
			handles[name]:Disconnect()
			handles[name] = nil
			if change > 1 then
				handle(name, math.max(1, rng:NextInteger(-2, 3)))
			end
		elseif change <= 12 and handles[name] == nil then
			handle(name, math.max(1, rng:NextInteger(-2, 3)))
		elseif change == 13 and guards[name] == nil then
			guards[name] = S[name].Guard(function(_, v)
				return v ~= 7
			end)
		elseif change <= 26 and guards[name] ~= nil then
			guards[name]:Disconnect()
			guards[name] = nil
		elseif change == 27 then
			S.Note.Fire(sim.Players[rng:NextInteger(1, #sim.Players)], step)
		end
		for _, p in sim.Players do
			local C = sim.As(p)
			for _ = 1, math.max(0, rng:NextInteger(-3, 4)) do
				id += 1
				local mine, op = id, OPS[rng:NextInteger(1, #OPS)]
				local a, b, c: any = rng:NextInteger(0, 255), rng:NextInteger(0, 255), rng:NextInteger(0, 255)
				local options = if op == "Once" then { Key = `k{b % 40}` } else nil
				if op == "Nothing" then
					a = nil
				elseif op == "Look" then
					a = { id = a % 256, deep = b > 100 }
				end
				sim.Spawn(function()
					local r = if op == "Sum" then C.Sum.Try(a, b, c) else C[op].Try(a, options)
					note(p, "got", mine, op, r.Ok, if r.Ok then r.Value else r.Error)
				end)
			end
			if rng:NextInteger(1, 5) == 1 then
				C.Say.Fire(step % 256)
			end
		end
		Harness.Frames(sim, rng:NextInteger(1, 2))
	end
	step += 1
	sim.Run(8)
	logs.Stop()
	for _, l in logs.Records do
		local line = string.gsub(string.match(l.Message, "[^\n]*") :: string, "table: [%xx]+", "table")
		note("", "log", l.Code, l.Level, line)
	end
	for _, path in OPS do
		note("", "stats", path, Runtime.Member(srt, members[path]).Stats)
	end
	for _, p in sim.Players do
		local crt = Harness.Client(sim, p)
		for _, path in OPS do
			note(p, "stats", path, Runtime.Member(crt, members[path]).Stats)
		end
		note(p, "client rest", crt.Client._RpcCount, next(crt.Client.RpcOut) == nil, crt.Stats.Security.RpcTimeouts)
		local ps = srt.PlayerStates[p]
		note(p, "rest", ps.RpcInFlight, ps.Zombies, ps.SuspendedListeners, ps.Strikes, ps.BytesOut)
		expect({ next(ps.RpcIn), next(ps.RpcPerMember) } :: { any }).toEqual({})
	end
	counts.Served = served()
	restore()
	return log, counts
end

describe("The short ways of a call", function()
	for _, mode in Harness.Modes do
		for _, side in { "Server", "Client" } do
			it(`give every player the game that the {side:lower()}'s long way gives ({mode})`, function()
				local short: Counts, long: Counts =
					{ Served = 0, Asked = 0, Parsed = 0 }, { Served = 0, Asked = 0, Parsed = 0 }
				for seed = 1, 4 do
					local mine, a = game1(seed, mode, nil)
					local theirs, b = game1(seed, mode, side :: any)
					for key, n in a do
						short[key] += n
						long[key] += b[key]
					end
					for who, lines in mine do
						for i, line in lines do
							if line ~= theirs[who][i] then
								expect(`seed {seed} {who} {i}: {line}`).toBe(`seed {seed} {who} {i}: {theirs[who][i]}`)
							end
						end
						expect(#lines).toBe(#theirs[who])
						expect(if who == "" then 0 else #lines).toBeGreaterThanOrEqual(who == "" and 0 or 700)
					end
				end
				expect(short.Served).toBeGreaterThan(400)
				expect(short.Asked).toBeGreaterThan(800)
				if side == "Client" then
					expect(long.Asked).toBe(0)
					expect(long.Parsed - short.Parsed).toBeGreaterThan(800)
				end
			end)
		end
	end
end)

describe("A request that needs nothing but its handler", function()
	it("is one of a handler that could not see its context, of a call without guard, key and budget", function()
		local w = world()
		local S, runs = w.S, counted()
		local function served(name: string, ...): boolean
			w.Try(name, ...)
			w.Sim.Step(4)
			local before = runs()
			local got = w.Try(name, ...)
			w.Sim.Step(4)
			expect(got().Ok).toBe(true)
			expect(runs() - before).toBe(if w.Plan(name) then 1 else 0)
			return runs() > before
		end
		local two = function(_p, v)
			return v
		end
		local echo = S.Echo.Handle(two)
		expect(served("Echo", 1)).toBe(true)
		local guard = S.Echo.Guard(function()
			return true
		end)
		expect(served("Echo", 1)).toBe(false)
		guard:Disconnect()
		expect(served("Echo", 1)).toBe(true)
		echo:Disconnect()
		echo = S.Echo.Handle(function(_p, v, _context)
			return v
		end)
		expect(served("Echo", 1)).toBe(false)
		echo:Disconnect()
		echo = S.Echo.Handle(function(_p, ...)
			return (...)
		end)
		expect(served("Echo", 1)).toBe(false)
		echo:Disconnect()
		local waits = true
		S.Echo.Handle(function(_p, v)
			if waits then
				w.Wait(0.01)
			end
			return v
		end)
		expect(served("Echo", 1)).toBe(false)
		waits = false
		expect(served("Echo", 1)).toBe(false) -- the handler has already waited
		S.Once.Handle(two)
		expect(served("Once", 1, { Key = "a" })).toBe(false)
		S.Metered.Handle(two)
		expect(served("Metered", 1)).toBe(false)
		S.Sum.Handle(function(_p, a, b, c)
			return a + b + c
		end)
		expect(served("Sum", 1, 2, 3)).toBe(true) -- third parameter is an argument
		S.Text.Handle(function()
			return "a longer answer"
		end)
		expect(served("Text", 1)).toBe(true)
		-- A length of 60 bytes needs one byte to encode and 64 needs two.
		for _, name in { "Full", "Over" } do
			local wide = { a = 1, b = 2.5, c = -3, d = 4, e = 5, f = 1e300, g = 7, h = 8 }
			S[name].Handle(function()
				return wide
			end)
			expect(served(name, 1)).toBe(true)
			local got = w.Try(name, 2)
			w.Sim.Step(4)
			expect(got()).toEqual({ Ok = true, Value = wide })
		end
	end)

	it("is the only one of its player's: beside another, late ones too, or a backlog, it takes the long way", function()
		local w = world()
		local runs, wait = counted(), 0
		w.S.Held.Handle(function(_p, v)
			if wait > 0 then
				w.Wait(wait)
			end
			return v
		end)
		w.S.Echo.Handle(function(_p, v)
			return v
		end)
		local function short(): boolean
			local before = runs()
			local got = w.Try("Echo", 5)
			w.Sim.Step(4)
			expect(got().Value).toBe(5)
			return runs() > before
		end
		w.Try("Held", 1)
		short()
		expect(short()).toBe(true)
		wait = 1.6 -- past the 1-second timeout
		w.Try("Held", 1)
		w.Sim.Step(4)
		expect({ w.Ps.RpcInFlight, short() } :: { any }).toEqual({ 1, false })
		w.Sim.Run(1.1)
		expect({ w.Ps.RpcInFlight, w.Ps.Zombies, short() } :: { any }).toEqual({ 0, 1, false })
		w.Sim.Run(1)
		expect({ w.Ps.Zombies, short() } :: { any }).toEqual({ 0, true })
		Harness.Session(w.Sim, w.Alice).BacklogBytes = 1
		expect(short()).toBe(false)
	end)

	it("counts in the player's calls while its handler runs", function()
		local w = world()
		local seen = {}
		w.S.Echo.Handle(function(p, v)
			table.insert(seen, w.Sim.ServerNet.Server.StatsFor(p).RpcInFlight)
			return v
		end)
		for _ = 1, 3 do
			w.Try("Echo", 1)
			w.Try("Echo", 2)
			w.Sim.Step(4)
		end
		expect(seen).toEqual({ 1, 1, 1, 1, 1, 1 })
		expect(w.Ps.RpcInFlight).toBe(0)
	end)

	-- A separate first request prepares the direct path for the next one.
	local function ready(w: World, name: string)
		w.Try(name, 1)
		w.Sim.Step(4)
		expect(w.Plan(name)).toBeTruthy()
	end

	it("is a call like any other once its handler waits: it counts, times out and is answered", function()
		local w = world()
		local wait = 0
		w.S.Held.Handle(function(_p, v)
			if wait > 0 then
				w.Wait(wait)
			end
			if v == 13 then
				error("late")
			end
			return v
		end)
		for _, case in { { 0.3, 5, true, 5 }, { 0.3, 13, false, "HandlerError" }, { 2, 5, false, "Timeout" } } do
			wait = 0
			local ms = Runtime.Member(w.Rt, members.Held)
			ms.Yielded, ms._Plain = false, nil
			ready(w, "Held")
			wait = case[1]
			local got = w.Try("Held", case[2])
			w.Sim.Step(3)
			expect({ w.Ps.RpcInFlight, w.Ps.RpcPerMember[ms], w.Ps.SuspendedListeners }).toEqual({ 1, 1, 1 })
			expect(w.Rt.Rpc.In[w.Ps.RpcIn] == w.Ps).toBe(true)
			w.Sim.Run(1.7)
			local result = got()
			expect({ result.Ok, if result.Ok then result.Value else result.Error }).toEqual({ case[3], case[4] })
			expect({ w.Ps.RpcInFlight, w.Ps.Zombies }).toEqual({ 0, if case[1] > 1 then 1 else 0 })
			w.Sim.Run(2)
			expect({ w.Ps.Zombies, w.Ps.SuspendedListeners, next(w.Ps.RpcIn) } :: { any }).toEqual({ 0, 0 })
		end
	end)

	it("frees its slot at the deadline, though nothing else has one", function()
		local w = world()
		local wait = false
		w.S.Held.Handle(function(_p, v)
			if wait then
				w.Wait(3)
			end
			return v
		end)
		ready(w, "Held")
		w.Sim.Run(3)
		wait = true
		w.Try("Held", 1)
		w.Sim.Step(3)
		local _, held = next(w.Ps.RpcIn)
		local clock = w.Rt.Clock.Now
		while w.Ps.RpcInFlight > 0 and clock() < held.Deadline + 1 do
			Harness.MockNet.Step(w.Sim._MockNet)
		end
		expect(clock() - held.Deadline).toBeLessThan(0.06)
		expect(w.Ps.Zombies).toBe(1)
	end)

	it("keeps the Timeout it began with through a reload, and the next one has the new", function()
		local function define(timeout: number): any
			return Net.Define("PlainReload", { Held = Net.Call(t.U8, t.U8, { Timeout = timeout }) })
		end
		local w = world(1, nil, 1, define(2))
		local reload, wait = nil, 0
		w.S.Held.Handle(function(_p, v)
			if reload ~= nil then
				Runtime.Register(w.Rt, Harness.Internal.BundleRecord(define(reload)))
				reload = nil
			end
			if wait > 0 then
				w.Wait(wait)
			end
			return v
		end)
		ready(w, "Held")
		reload, wait = 0.1, 0.4
		local got = w.Try("Held", 5)
		w.Sim.Run(1)
		expect(got()).toEqual({ Ok = true, Value = 5 })
		local ms = w.Member("Held")
		ms.Yielded, ms._Plain, wait = false, nil, 0
		ready(w, "Held")
		Runtime.Register(w.Rt, Harness.Internal.BundleRecord(define(0.3)))
		expect(ms._Plain).toBeNil()
		ready(w, "Held")
		wait = 1
		w.Try("Held", 6)
		w.Sim.Run(0.2)
		expect(w.Ps.RpcInFlight).toBe(1)
		w.Sim.Run(0.2)
		expect({ w.Ps.RpcInFlight, w.Ps.Zombies }).toEqual({ 0, 1 })
	end)

	it("is over once its handler has returned, though a converter of the answer waits", function()
		local w = world(1, nil, 1, Edges)
		w.S.Odd.Handle(function(_p, v)
			return v
		end)
		ready(w, "Odd")
		local got = w.Try("Odd", 2)
		w.Sim.Step(4)
		expect({ w.Ps.RpcInFlight, next(w.Ps.RpcIn), next(w.Ps.RpcPerMember) } :: { any }).toEqual({ 0 })
		assert(coroutine.resume(converting :: thread))
		w.Sim.Step(4)
		expect(got()).toEqual({ Ok = true, Value = 2 })
		got = w.Try("Odd", 3)
		w.Sim.Step(4)
		expect(got()).toEqual({ Ok = true, Value = 3 })
	end)

	it("takes no value where none belongs, and leaves out its handler's", function()
		local w = world()
		local answer: any = nil
		w.S.Nothing.Handle(function()
			return answer
		end)
		for i = 1, 3 do
			answer = nil
			local good, raised = w.Try("Nothing"), nil
			w.Sim.Spawn(function()
				raised = not pcall(w.C.Nothing.Try, 5)
			end)
			w.Sim.Step(4)
			answer = 5
			local bad = w.Try("Nothing")
			w.Sim.Step(4)
			expect({ i, good(), raised, bad() } :: { any }).toEqual({ i, { Ok = true }, true, { Ok = true } })
		end
	end)

	it("is checked, and so is its answer, where they take no bytes", function()
		local w = world(1, nil, 1, Edges)
		w.S.Give.Handle(function(_p, v)
			return v
		end)
		w.S.Take.Handle(function(_p, v)
			return if v == 1 then 5 else nil
		end)
		w.S.Part.Handle(function()
			return nil
		end)
		for i = 1, 3 do
			local given, taken, none, part = w.Try("Give", 5), w.Try("Take", 1), w.Try("Take", 2), w.Try("Part", 1)
			local raised
			w.Sim.Spawn(function()
				raised = not pcall(w.C.Give.Try, nil)
			end)
			w.Sim.Step(5)
			expect({ i, given().Value, taken().Value, none().Error, part().Error, raised } :: { any }).toEqual({
				i,
				7,
				7,
				"HandlerError",
				"HandlerError",
				true,
			})
		end
	end)

	it("has a number of two bytes when its caller has no other left", function()
		local w = world()
		local most = 0
		Rpc.Plain = function(rt, ms, plan, player, ps, session, corr, ...)
			most = math.max(most, corr)
			return plain(rt, ms, plan, player, ps, session, corr, ...)
		end
		w.S.Echo.Handle(function(_p, v)
			return v
		end)
		ready(w, "Echo")
		table.clear(Harness.Client(w.Sim, w.Alice).Client._Free)
		for i = 1, 4 do
			local got = w.Try("Echo", i)
			w.Sim.Step(4)
			expect(got()).toEqual({ Ok = true, Value = i })
		end
		expect(most).toBeGreaterThanOrEqual(128)
	end)

	it("is answered after what the reading of its reply sends", function()
		local w = world()
		local heard = {}
		w.C.Note.On(function(v)
			table.insert(heard, v)
		end)
		w.S.Full.Handle(function(p, v)
			w.S.Note.Fire(p, 900 + v)
			return setmetatable({ a = 1, b = 2, c = 3, d = 4, e = 5, f = 6, g = 7 }, {
				__index = function()
					w.S.Note.Fire(p, v)
					return v * 100
				end,
			})
		end)
		w.S.Look.Handle(function(p, v)
			w.S.Note.Fire(p, 900 + v.id)
			return setmetatable({ ok = true, at = { x = 1, y = 2 } }, {
				__index = function(_, key)
					if key ~= "n" then
						return nil
					end
					w.S.Note.Fire(p, v.id)
					return v.id * 100
				end,
			})
		end)
		for id = 1, 3 do
			table.clear(heard)
			w.Sim.Spawn(function()
				local result = w.C.Look.Try({ id = id, deep = false })
				table.insert(heard, if result.Ok then result.Value.n else result.Error)
			end)
			w.Sim.Step(4)
			expect(heard).toEqual({ 900 + id, id, id * 100 })
			table.clear(heard)
			w.Sim.Spawn(function()
				local result = w.C.Full.Try(id)
				table.insert(heard, if result.Ok then result.Value.h else result.Error)
			end)
			w.Sim.Step(4)
			expect(heard).toEqual({ 900 + id, id, id * 100 })
		end
	end)

	it("ends at its Timeout with CancelOnTimeout", function()
		local w = world()
		local ended, wait = 0, false
		w.S.Cut.Handle(function(_p, v)
			if wait then
				w.Wait(2)
				ended += 1
			end
			return v
		end)
		ready(w, "Cut")
		wait = true
		local got = w.Try("Cut", 1)
		w.Sim.Run(3)
		expect(got().Error).toBe("Timeout")
		expect({ ended, w.Ps.RpcInFlight, w.Ps.Zombies, w.Ps.SuspendedListeners }).toEqual({ 0, 0, 0, 0 })
	end)

	it("is let go of, with all it holds, when its handler never returns", function()
		local gone = setmetatable({}, { __mode = "k" })
		local function play()
			local w = world()
			local hold = false
			w.S.Cut.Handle(function(_p, v)
				if hold then
					gone[coroutine.running()] = "thread"
					coroutine.yield()
				end
				return v
			end)
			ready(w, "Cut")
			hold = true
			local got = w.Try("Cut", 2)
			w.Sim.Run(3)
			expect(got().Error).toBe("Timeout")
			gone[w.Rt], gone[w.Alice] = "runtime", "player"
			track.Cleanup()
		end
		play()
		for _ = 1, 3 do -- full collection cycles
			local mark = setmetatable({}, { __mode = "k" })
			mark[{}] = true
			while next(mark) ~= nil do
				local _ = table.create(32)
			end
		end
		expect(gone).toEqual({})
	end)

	it("comes to nothing when its handler stops the server, also after a wait", function()
		for _, wait in { false, true } do
			local seen = {}
			for i, long in { false, true } do
				restore()
				if long then
					general()
				end
				local w = world()
				local stop, waits = false, nil
				w.S.Echo.Handle(function(_p, v)
					if stop then
						Runtime.Stop(w.Rt)
						if wait then
							waits = coroutine.running()
							coroutine.yield()
						end
					end
					return v
				end)
				ready(w, "Echo")
				local session, stats = Harness.Session(w.Sim, w.Alice), w.Member("Echo").Stats
				local before = stats.BytesOut
				stop = true
				local got = w.Try("Echo", 2)
				w.Sim.Step(4)
				if waits ~= nil then
					assert(coroutine.resume(waits))
				end
				seen[i] = { got().Error, session.Rel.N, stats.BytesOut - before, w.Ps.RpcInFlight }
			end
			expect(seen[1]).toEqual({ "Disconnected", 0, 0, seen[2][4] })
			expect(seen[2]).toEqual(seen[1])
		end
	end)

	it("is refused with Busy once its Timeout has passed before its handler began", function()
		local w = world()
		local net, ran = w.Sim._MockNet, 0
		w.S.Held.Handle(function(_p, v)
			ran += 1
			if v == 9 then
				net.Now += 1.5 -- simulate a handler stalling the server
			end
			return v
		end)
		ready(w, "Held")
		ran = 0
		local first, second = w.Try("Held", 9), w.Try("Held", 2)
		w.Sim.Step(6)
		expect(ran).toBe(1)
		expect({ first() ~= nil, second() ~= nil }).toEqual({ true, true })
		expect(Runtime.Member(w.Rt, members.Held).Stats.Rpc.Busy).toBe(1)
	end)

	it("is refused with Closing once the server closes", function()
		local w = world()
		local ran = 0
		w.S.Echo.Handle(function(_p, v)
			ran += 1
			return v
		end)
		ready(w, "Echo")
		Harness.MockNet.Close(w.Sim._MockNet)
		for i = 1, 3 do
			local got = w.Try("Echo", 2)
			w.Sim.Step(4)
			-- The caller sees Closing only as Disconnected.
			expect({ i, ran, got().Error } :: { any }).toEqual({ i, 1, "Disconnected" })
		end
	end)

	it("does not run for a player whom the call before it kicked", function()
		local w = world(1, nil, 2)
		local kick, ran = false, 0
		w.S.Echo.Handle(function(p, v)
			ran += 1
			if kick then
				w.Sim.RemovePlayer(p)
			end
			return v
		end)
		ready(w, "Echo")
		local stats = w.Member("Echo").Stats
		local before = stats.BytesOut
		kick, ran = true, 0
		w.Try("Echo", 2)
		w.Try("Echo", 3)
		w.Sim.Step(5)
		expect({ ran, stats.BytesOut - before }).toEqual({ 1, 0 })
	end)

	it("is not answered when its handler kicks the caller, also when it then waits", function()
		for _, wait in { false, true } do
			local w = world(1, nil, 2)
			local kick = false
			w.S.Echo.Handle(function(p, v)
				if kick then
					w.Sim.RemovePlayer(p)
					if wait then
						w.Wait(0.2)
					end
				end
				return v
			end)
			ready(w, "Echo")
			kick = true
			local frames = Harness.CaptureS2C(w.Sim, w.Alice, "R")
			w.Try("Echo", 2)
			w.Sim.Run(1)
			expect(w.Rt.PlayerStates[w.Alice]).toBeNil()
			expect({ #frames, w.Ps.RpcInFlight, next(w.Ps.RpcIn) } :: { any }).toEqual({ 0, 0 })
			expect(Harness.Leaks(w.Rt, w.Alice)).toEqual({})
			track.Cleanup()
		end
	end)
end)
