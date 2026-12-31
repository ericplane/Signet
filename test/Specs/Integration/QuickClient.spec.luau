--!nonstrict
-- Session/Client.receive can read a plain frame and call its listeners in one function,
-- as the gate does. Replay each game with and without that path and compare deliveries,
-- logs, counts and retained client state.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local Signet = ReplicatedStorage.Packages.Signet
local Armed = require(Signet.Sched.Armed)
local Dispatch = require(Signet.Sched.Dispatch)
local GroupKey = require(Signet.Session.GroupKey)
local Server = require(Signet.Session.Server)
local Records = require(Signet.Wire.Records)
local Ids = require(Signet.Wire.Ids)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T
local Pair = t.Struct({ id = t.U8, at = t.Vector3() })

local reads = 0 -- calls to the game's custom Read
local function custom(name: string)
	return t.Custom({
		Id = name,
		MinSize = 1,
		MaxSize = 1,
		Write = function(b, c, v)
			buffer.writeu8(b, c, v)
			return 1
		end,
		Read = function(b, c)
			reads += 1
			local v = buffer.readu8(b, c)
			if v > 200 then
				error("not this one", 0)
			end
			return v, 1
		end,
	})
end

local Bundle = Net.Define("QuickClient", {
	One = Net.ToClient(t.U8),
	None = Net.ToClient(t.None),
	Two = Net.ToClientArgs(function(_a: number, _b: number) end)(t.U8, t.F32),
	Three = Net.ToClientArgs(function(_a: number, _b: number, _c: string) end)(t.U8, t.U16, t.String(30)),
	Four = Net.ToClientArgs(function(_a: number, _b: number, _c: number, _d: number) end)(t.U8, t.U8, t.U8, t.U8),
	Ranged = Net.ToClient(t.Struct({ a = t.Int(0, 10), s = t.Optional(t.String(20)) })),
	List = Net.ToClient(t.Array(Pair, 200)),
	Who = Net.ToClient(t.Struct({ who = t.Optional(t.Instance.Player), n = t.U8 })),
	Any = Net.ToClient(t.Unknown(200)),
	When = Net.ToClient(t.Timestamp),
	Own = Net.ToClient(custom("QuickClient")),
	Late = Net.ToClient(t.U8),
	Ints = Net.ToClient(t.Array(t.Int(0, 10), 40)),
	Solo = Net.ToClient(t.U8),
	Words = Net.ToClient(t.Struct({ a = t.String(20), n = t.Int(0, 10) })),
	Loose = Net.ToClient(t.U8, { Delivery = "Unreliable" }),
	Puff = Net.ToClient(Pair, { Delivery = "Unreliable" }),
	Spot = Net.ToClient(Pair, { Delivery = "Latest", LatestKey = "id" }),
	Last = Net.ToClient(t.U16, { Delivery = "Latest" }),
	Flags = Net.ToClient(t.Map(t.Bool, t.U8, 2), { Delivery = "Latest" }),
	Both = Net.ToClient(t.U8, { Delivery = "Unordered" }),
	Coins = Net.Value(t.U32, { Default = 0 }),
	Name = Net.Value(t.String(20), { Default = "" }),
	Bag = Net.Value(t.Map(t.U8, t.U16, 40), { Default = {}, Delta = true }),
	Ask = Net.Call(t.U8, t.U8),
	Text = Net.Call(t.U8, t.String(100)),
	Choice = Net.Call(t.U8, t.Int(0, 10)),
	Foreign = Net.Call(t.U8, custom("QuickClientReply")),
	Open = Net.Call(t.U8, t.U8, { Timeout = 2 }), -- unanswered by the server
	Vague = Net.Call(t.U8, t.String(100), { Timeout = 2 }), -- unanswered by the server
})
local Extra = Net.Define("QuickClientExtra", {
	E = Net.ToClient(t.U8),
	F = Net.ToClient(t.U8, { Delivery = "Unreliable" }),
}, { Audience = "Granted" })

local records = { Harness.Internal.BundleRecord(Bundle), Harness.Internal.BundleRecord(Extra) }

local track = Harness.Tracker()
local restore: { () -> () } = {}
afterEach(function()
	for _, fn in restore do
		fn()
	end
	table.clear(restore)
	track.Cleanup()
end)

local MODES: { [string]: any } = {
	Off = { Mode = "Off" },
	Integrity = { Mode = "Integrity" },
	Signed = Harness.SignedS2C({ Mode = "Integrity" }),
}

type World = { [string]: any }

local function show(v: any): string
	if type(v) == "table" then
		local list = {}
		for k, x in v do
			table.insert(list, `{tostring(k)}={show(x)}`)
		end
		table.sort(list)
		return `\{{table.concat(list, " ")}\}`
	end
	return tostring(v)
end

local function world(quick: boolean, options: any): World
	local signed = options == MODES.Signed
	options = table.clone(options)
	options.Players, options.Seed, options.Defines = 2, 5, { Extra }
	local sim = track.Loopback(Bundle, options)
	local player = sim.Players[1]
	local rt = Harness.Client(sim, player)
	local w: World = {
		Sim = sim,
		Player = player,
		Rt = rt,
		S = sim.Server,
		C = sim.As(player),
		Log = {},
		Parses = 0,
		Signed = signed,
	}
	w.Waiting = {}
	reads = 0
	function w.Note(...)
		table.insert(w.Log, table.concat({ ... }, " "))
	end
	-- The simulator's wait cannot resume a live client's listener thread.
	function w.Wait()
		local co = coroutine.running()
		table.insert(w.Waiting, co)
		coroutine.yield()
	end
	for _, name in
		{
			"One",
			"None",
			"Two",
			"Words",
			"Three",
			"Four",
			"Ranged",
			"List",
			"Who",
			"Any",
			"When",
			"Own",
			"Loose",
			"Puff",
			"Spot",
		}
	do
		w.C[name].On(function(...)
			w.Note(name, select("#", ...), show({ ... }))
			if w.Act then
				w.Act(name)
			end
		end)
	end
	-- Put a payload the server would never send behind the lane's unsigned header.
	-- Measure ahead from the newest datagram and epoch from the current group epoch.
	function w.Put(lane: string, payload: string, ahead: number?, epoch: number?)
		local cs, group = rt.Client, rt.GroupKey
		local head = ""
		if lane == "B" or lane == "V" then
			head = if rt.Profile.Mode == "Off" then "" else string.char((group.Current + (epoch or 0)) % 256)
		end
		if lane == "U" or lane == "V" then
			local rx = if lane == "U" then cs.RxU else group.Epochs[group.Current].RxV
			head ..= string.pack("<I2", (rx.Highest + (ahead or 1)) % 65536)
		end
		for _, slot in sim._MockNet.Conns[player].Listeners[lane] do
			slot.Fn(buffer.fromstring(head .. payload))
		end
	end
	-- Build the member's wire ID and record for the selected lane.
	function w.Id(lane: string, path: string): string
		local ms = Harness.Internal.Runtime.Member(rt, records[1].ByPath[path] or records[2].ByPath[path])
		local _, ids = nil, rt.Client.IdsS2C
		if lane == "B" or lane == "V" then
			_, ids = GroupKey.ForReceive(rt, rt.GroupKey.Current, lane)
		end
		local id = if ms.GlobalS2C then Ids.Encode(ids, ms.GlobalS2C) else 127 -- ID still unknown
		return if id < 128 then string.char(id) else string.char(id % 128 + 128, id // 128)
	end
	function w.Rec(lane: string, path: string, body: string, refs: number?): string
		local size = if lane == "B" or lane == "V" then string.char(2 * #body + (refs or 0)) else ""
		return w.Id(lane, path) .. size .. body
	end
	for _, name in { "Last", "Flags", "Both" } do
		w.C[name].On(function(v)
			w.Note(name, show(v))
		end)
	end
	for _, name in { "Coins", "Name", "Bag" } do
		w.C[name].Observe(function(v, before, changed)
			w.Note(name, show(v), show(before), show(changed))
			if w.Act then
				w.Act(name)
			end
		end)
	end
	sim.AsOf(Extra, player).E.On(function(v)
		w.Note("E", v)
	end)
	w.C.Ints.On(function(v)
		w.Note("Ints", #v)
	end)
	sim.AsOf(Extra, player).F.On(function(v)
		w.Note("F", v)
	end)
	for _, name in { "Ask", "Choice", "Foreign" } do
		w.S[name].Handle(function(_, v)
			return v
		end)
	end
	w.S.Text.Handle(function(_, v)
		return string.rep("t", v % 101)
	end)
	for _, name in { "Open", "Vague" } do
		w.S[name].Handle(function()
			coroutine.yield()
			return nil :: any
		end)
	end
	-- Run the call on its own thread and record its result. The caller can take the
	-- same actions as a listener.
	local asked = 0
	function w.Ask(name: string, v: number)
		asked += 1
		local n = asked
		task.spawn(function()
			local result = w.C[name].Try(v)
			w.Note("answer", n, name, tostring(result.Ok), show(if result.Ok then result.Value else result.Error))
			if w.Act and not pcall(w.Act, name) then
				w.Note("the caller raised")
			end
		end)
	end
	rt.Studio = false
	if not quick then
		local real = rt._Ways
		rt._Ways = setmetatable({}, {
			__index = function(_, k)
				return if k <= 4 then false else real[k]
			end,
			__newindex = function(_, k, v)
				if k > 4 then
					real[k] = v
				end
			end,
		})
	end
	Armed.Bump(rt)
	sim.Step(30)
	local logs = Harness.Logs()
	local parse, run = Records.Parse, Dispatch.Run
	Records.Parse = function(r, ...)
		w.Parses += if r == rt then 1 else 0
		return parse(r, ...)
	end
	w.Runs = 0
	Dispatch.Run = function(r, owner, at, rest)
		w.Runs += if r == rt and not rest then 1 else 0
		return run(r, owner, at, rest)
	end
	table.insert(restore, function()
		logs.Stop()
		Records.Parse, Dispatch.Run = parse, run
	end)
	-- Capture the client state left by received frames.
	function w.Kept(): string
		local out, cs = {}, rt.Client
		for lane, counts in rt.Stats.Lanes do
			table.insert(out, `{lane} {counts.FramesIn} {counts.BytesIn}`)
		end
		for k, v in rt.Stats.Security do
			if v ~= 0 then
				table.insert(out, `{k} {show(v)}`)
			end
		end
		for _, ms in rt.Members do
			local stats = ms.Stats
			local dropped = {}
			for reason, n in stats._ByReason or {} do
				table.insert(dropped, `{reason} {n}`)
			end
			table.sort(dropped)
			table.insert(out, `{ms.FullName} {stats.Received} {stats.BytesIn} {table.concat(dropped, " ")}`)
			for lane, heard in ms.LatestRx or {} do
				local seqs = {}
				if type(lane) == "string" then
					for key, seq in heard do
						if type(seq) == "number" then
							table.insert(seqs, `{if type(key) == "table" then key[1] else tostring(key)}:{seq}`)
						end
					end
				end
				table.sort(seqs)
				table.insert(out, `{ms.FullName} {show(lane)} {table.concat(seqs, " ")}`)
			end
		end
		table.sort(out)
		local state = rt.Sched.Dispatch
		table.insert(out, `state {cs.State} {rt.GroupKey.Current} want {tostring(cs._P.WantKeyframes)}`)
		table.insert(out, `R {if cs.RxR then cs.RxR.Last else 0} U {if cs.RxU then cs.RxU.Highest else 0}`)
		table.insert(out, `counters {rt._Ways[5]} {rt._Ways[6]} reader {buffer.len(cs._P.Reader.Buf)} own {reads}`)
		table.insert(
			out,
			`staged {tostring(next(state.Staged))} {state.Count} {state.Cursor} {tostring(state.Active)} {tostring(
				state.CurMs
			)}`
		)
		return table.concat(out, "; ")
	end
	function w.End(): { string }
		w.Act = nil
		for _, co in w.Waiting do
			assert(coroutine.resume(co))
		end
		sim.Step(20)
		w.Note(w.Kept())
		table.remove(restore)()
		for _, l in logs.Records do
			w.Note("log", l.Code, l.Level, (string.match(l.Message, "[^\n]*")))
		end
		return w.Log
	end
	return w
end

local function both(script: (World) -> (), options: any): World
	local w = world(true, options)
	script(w)
	local log = w.End()
	local other = world(false, options)
	script(other)
	local theirs = other.End()
	for i, line in log do
		if line ~= theirs[i] then
			-- Show only the differing parts of a long line.
			local mine, its = string.split(line, "; "), string.split(theirs[i] or "", "; ")
			for k = #mine, 1, -1 do
				if #mine > 1 and mine[k] == its[k] then
					table.remove(mine, k)
					table.remove(its, k)
				end
			end
			local before = {}
			for k = math.max(1, i - 12), i - 1 do
				table.insert(before, string.sub(log[k], 1, 60))
			end
			local head = table.concat(before, "\n") .. "\n"
			expect(head .. table.concat(mine, "; ")).toBe(head .. table.concat(its, "; "))
		end
	end
	expect(#log).toBe(#theirs)
	return w
end

describe("a frame of plain records", function()
	for name, options in MODES do
		it(`goes from the remote to its listeners without the parser or a runner ({name})`, function()
			local done = both(function(w)
				local S, p = w.S, w.Player
				local function send()
					S.One.FireAll(1)
					S.Two.FireAll(2, 0.5)
					S.Three.FireAll(3, 4, "five")
					S.None.FireAll()
					w.Sim.Step(3)
					S.Loose.FireAll(6)
					S.Spot.FireAll({ id = 1, at = Vector3.one })
					w.Sim.Step(3)
					S.One.Fire(p, 7)
					S.Coins.SetFor(p, w.Coins or 0)
					w.Sim.Step(3)
					S.Loose.Fire(p, 8)
					w.Sim.Step(3)
					S.One.FireAll(9)
					w.Sim.Step(3)
				end
				send()
				w.Rt._Ways[6] = 100 -- skip DecodeMs sampling
				w.Parses, w.Runs, w.Coins = 0, 0, 10
				w.First = #w.Log
				send()
				w.Calls = { w.Parses, w.Runs }
			end, options)
			local list = {}
			for i = done.First + 1, done.First + 10 do
				table.insert(list, string.match(done.Log[i], "^%a+"))
			end
			expect(list).toEqual({ "One", "Two", "Three", "None", "Spot", "Loose", "Coins", "One", "Loose", "One" })
			expect(done.Calls).toEqual({ 0, 0 })
		end)
	end

	it("leaves one with four arguments, a waiting one and one in Studio to the runner", function()
		for _, studio in { false, true } do
			local done = both(function(w)
				w.S.One.FireAll(1)
				w.S.Four.FireAll(1, 2, 3, 4)
				w.Sim.Step(3)
				w.Rt.Studio = studio
				Armed.Bump(w.Rt)
				w.S.One.FireAll(1)
				w.Sim.Step(3)
				w.Rt._Ways[6] = 100
				function w.Act(name)
					if name == "Two" then
						w.Wait()
						w.Note("waited")
					end
				end
				w.S.One.FireAll(2)
				w.S.Four.FireAll(1, 2, 3, 4)
				w.S.Two.FireAll(5, 6)
				w.S.One.FireAll(7)
				w.Sim.Step(3)
				w.S.Two.FireAll(8, 9)
				w.Sim.Step(3)
			end, MODES.Off)
			expect(table.find(done.Log, "waited")).never.toBeNil()
		end
	end)
end)

local function play(w: World, seed: number, steps: number)
	local random = Random.new(seed)
	local function roll(n: number): number
		return random:NextInteger(1, n)
	end
	local S, p, sim, rt = w.S, w.Player, w.Sim, w.Rt
	local SX = sim.ServerOf(Extra)
	local held: { any } = {}
	-- Simulate frames that arrive truncated, altered, duplicated or late.
	local mock = sim._MockNet
	for _, lane in { "R", "B", "U", "V" } do
		for _, slot in mock.Conns[p].Listeners[lane] or {} do
			local fn = slot.Fn
			slot.Fn = function(f, ...)
				local n = buffer.len(f)
				local what = if n == 0 then 99 else roll(if w.Clean then 1000 else 40)
				local dgram = lane == "U" or lane == "V"
				if what == 1 and n > 1 then
					f = buffer.fromstring(buffer.readstring(f, 0, n - roll(math.min(n - 1, 4))))
				elseif what == 2 then
					buffer.writeu8(f, roll(n) - 1, roll(256) - 1)
				elseif what == 3 and dgram then
					fn(f, ...)
				elseif what <= 6 and dgram then
					table.insert(held, { fn, f, ... })
					return
				elseif what == 7 then
					f = buffer.fromstring(buffer.tostring(f) .. string.char(roll(256) - 1))
				end
				w.Note("frame", lane, n, what)
				fn(f, ...)
				w.Note(w.Kept())
			end
		end
	end
	local inside, hook = false, nil :: any
	function w.Act(name: string)
		if inside or roll(20) ~= 1 then
			return
		end
		local what = roll(9)
		w.Note("inside", what)
		if what == 1 then
			error("a listener's mistake", 0)
		elseif what == 2 then
			w.Wait()
			w.Note("waited", name)
			return
		end
		inside = true
		if what == 3 then
			Armed.Bump(rt)
		elseif what == 4 then
			w.C.Solo.Once(function(v)
				w.Note("once", v)
			end)
		elseif what == 5 and hook == nil then
			hook = sim.ClientNet(p).Use({
				Name = "QuickClient",
				Inbound = function()
					w.Note("hook")
					return true
				end,
			})
		elseif what == 6 and hook ~= nil then
			hook:Disconnect()
			hook = nil
		elseif what == 7 then
			w.C.Late.On(function(v)
				w.Note("late", v)
			end)
		elseif what == 8 and #held > 0 then -- another frame arrives during a read
			local one = table.remove(held, 1)
			one[1](table.unpack(one, 2))
		end
		inside = false
	end
	local function pair()
		return { id = roll(4), at = Vector3.new(roll(9), roll(9), 0) }
	end
	local SENDS: { [string]: () -> ...any } = {
		One = function()
			return roll(255)
		end,
		Solo = function()
			return roll(255)
		end,
		Words = function()
			return { a = string.rep("w", roll(20)), n = roll(11) - 1 }
		end,
		None = function() end,
		Two = function()
			return roll(255), roll(9)
		end,
		Three = function()
			return roll(255), roll(999), string.rep("x", roll(30))
		end,
		Four = function()
			return roll(9), roll(9), roll(9), roll(9)
		end,
		Ranged = function()
			return { a = roll(11) - 1, s = if roll(2) == 1 then "some" else nil }
		end,
		List = function()
			local list = {}
			for k = 1, roll(30) do
				list[k] = pair()
			end
			return list
		end,
		Who = function()
			return { who = if roll(2) == 1 then p else nil, n = roll(9) }
		end,
		Any = function()
			return { roll(9), "any" }
		end,
		When = function()
			return sim._ServerRuntime.ServerTimeNow
		end,
		Own = function()
			return roll(if roll(3) == 1 then 255 else 200)
		end,
		Late = function()
			return roll(255)
		end,
		Loose = function()
			return roll(255)
		end,
		Puff = pair,
		Spot = pair,
		Last = function()
			return roll(999)
		end,
		Flags = function()
			return { [true] = roll(9), [false] = 1 }
		end,
		Both = function()
			return roll(255)
		end,
	}
	local names = {}
	for name in SENDS do
		table.insert(names, name)
	end
	table.sort(names)
	local bag, unsigned = {}, not w.Signed
	local BODY: { [string]: () -> string } = {
		Words = function()
			return "\3xyz" .. string.char(roll(13) - 1) -- 2 of 13 values exceed 10
		end,
		Two = function()
			return string.char(roll(255)) .. string.pack("<f", roll(9))
		end,
		Puff = function()
			-- Either field order gives a valid Pair.
			return string.char(roll(4)) .. string.rep("\0", 12)
		end,
		Coins = function()
			return string.pack("<I4", roll(999))
		end,
	}
	BODY.Spot = BODY.Puff
	local crafted =
		{ "One", "One", "Two", "Words", "Loose", "Puff", "Spot", "Last", "Both", "Own", "Coins", "Bag", "E", "F" }
	local function var(n: number): string
		return if n < 128 then string.char(n) else string.char(n % 128 + 128, n // 128)
	end
	-- Most replies target a waiting call. Vary success, failure and whether the body
	-- matches the declared reply.
	local function reply(): string
		local out, numbers = rt.Client.RpcOut or {}, {}
		for corr in out do
			table.insert(numbers, corr)
		end
		table.sort(numbers)
		local corr = if #numbers > 0 and roll(8) ~= 1 then numbers[roll(#numbers)] else roll(400)
		if roll(12) == 1 and corr < 128 then
			-- Adding 256 preserves the low seven bits of the call number. The first
			-- byte also sets the continuation bit for the longer reply number.
			corr += 256
		end
		if roll(6) == 1 then
			return "\0\15" .. var(corr) .. string.char(roll(7)) .. (if roll(2) == 1 then "\0" else "\2no")
		end
		local pending = out[corr]
		local name = if pending then string.match(pending.Member.FullName, "%w+$") else "Ask"
		local text = name == "Text" or name == "Vague"
		local body = if text
			then string.rep("v", roll(101) - 1)
			else string.char(roll(if name == "Choice" then 12 else 255) - 1)
		body = if text then string.char(#body) .. body else body
		local damage = roll(14)
		if damage == 1 then
			body ..= "\1"
		elseif damage == 2 then
			body = string.sub(body, 1, -2)
		end
		local says = #body + (if roll(14) == 1 then roll(5) - 3 else 0)
		return "\0\3" .. var(corr) .. var(math.max(0, 2 * says) + (if roll(20) == 1 then 1 else 0)) .. body
	end
	local calls = { "Ask", "Text", "Choice", "Foreign", "Open", "Open", "Open", "Vague" }
	local function craft()
		local lane = ({ "R", "U", "B", "V" })[roll(4)]
		local list = {}
		for k = 1, roll(4) do
			if lane == "R" and roll(2) == 1 then
				list[k] = if k > 1 and roll(5) == 1 then list[k - 1] else reply()
				continue
			end
			local path = crafted[roll(#crafted)]
			if roll(8) ~= 1 then -- usually valid for the lane
				path = if lane == "R" or lane == "B"
					then ({ "One", "Two", "Words", "Coins", "E" })[roll(5)]
					else ({ "Loose", "Puff", "Spot", "F" })[roll(4)]
			end
			local body = if BODY[path] then BODY[path]() else string.char(roll(255))
			if roll(15) == 1 then
				body = if roll(2) == 1 then body .. "\1" else string.sub(body, 1, -2)
			end
			list[k] = w.Rec(lane, path, body, if roll(20) == 1 then 1 else 0)
		end
		w.Put(lane, table.concat(list), if roll(4) == 1 then -roll(30) else roll(3), if roll(20) == 1 then 1 else 0)
	end
	for _ = 1, steps do
		for _ = 1, roll(4) do
			local what = roll(40)
			if what <= 20 then
				local name = names[roll(#names)]
				if roll(3) == 1 then
					S[name].Fire(p, SENDS[name]())
				else
					S[name].FireAll(SENDS[name]())
				end
			elseif what == 21 then
				S.Coins.Set(roll(1000))
			elseif what == 22 then
				S.Coins.SetFor(p, roll(1000))
			elseif what == 23 then
				S.Name.Set(string.rep("n", roll(20)))
			elseif what == 24 then
				bag = table.clone(bag)
				bag[roll(20)] = roll(999)
				S.Bag.Set(bag)
			elseif what == 25 then
				local list = {}
				for k = 1, roll(4) do
					list[k] = { id = k, at = Vector3.new(roll(9), 0, 0) }
				end
				S.Spot.FireAllEach(list)
			elseif what == 26 then
				sim.ServerNet.Server[if roll(2) == 1 then "Grant" else "Revoke"](p, "QuickClientExtra")
			elseif what == 27 then
				SX.E.FireAll(roll(255))
			elseif what == 28 then
				w.Ask("Ask", roll(255))
			elseif what > 36 then
				w.Ask(calls[roll(#calls)], roll(12) - 1)
			elseif what == 29 and roll(4) == 1 then
				sim.ServerNet.Server.RotateGroupKey()
			elseif what == 30 then
				Armed.Bump(rt)
			elseif what > 30 and unsigned and rt.Client.State == "Ready" then
				craft()
			end
		end
		if #held > 0 and roll(3) == 1 then
			local one = table.remove(held, 1)
			one[1](table.unpack(one, 2))
			w.Note(w.Kept())
		end
		Harness.Frames(sim, roll(3))
	end
	w.Calls = { w.Parses, w.Runs }
end

describe("what a way knows of a record", function()
	it("releases the receive tables when a listener stops the client", function()
		local w = world(true, MODES.Off)
		w.Put("U", w.Rec("U", "Loose", "\1"))
		expect(w.Rt._Ways[2]).never.toBe(false)
		function w.Act()
			w.Sim.RemovePlayer(w.Player)
		end
		-- This frame would normally enable direct reads on return.
		Armed.Bump(w.Rt)
		w.Put("R", w.Rec("R", "One", "\3"))
		expect(w.Rt.State).toBe("Stopped")
		for i = 1, 4 do
			expect({ i, w.Rt._Ways[i] == false }).toEqual({ i, true })
		end
	end)

	it("releases the old session's receive tables at REHELLO", function()
		local w = world(true, MODES.Off)
		w.Put("U", w.Rec("U", "Loose", "\1"))
		expect(w.Rt._Ways[2]).never.toBe(false)
		w.Put("R", string.char(0, Harness.Const.Ctrl.Rehello, Harness.Const.Rehello.FlushError))
		expect(w.Rt.Client.State).never.toBe("Ready")
		for i = 1, 4 do
			expect({ i, w.Rt._Ways[i] == false }).toEqual({ i, true })
		end
	end)

	it("does not lend the outer control frame's refs to a reentrant receive", function()
		both(function(w)
			w.Put("R", w.Rec("R", "One", "\1"))
			w.Sim.ClientNet(w.Player).Client.OnQuarantined(function()
				w.Note("inside")
				w.Put("R", w.Rec("R", "Who", "\1\7"))
			end)
			local outer = buffer.fromstring(string.char(0, Harness.Const.Ctrl.Quarantined))
			for _, slot in w.Sim._MockNet.Conns[w.Player].Listeners.R do
				slot.Fn(outer, nil)
			end
			w.Note(w.Kept())
		end, MODES.Off)
	end)

	it("does not restore the old V window when a listener replaces the same epoch", function()
		both(function(w)
			local epoch = w.Rt.GroupKey.Current
			function w.Act()
				w.Act = nil
				w.Put("R", string.char(0, Harness.Const.Ctrl.Rekey, epoch) .. string.rep("\0", 40))
			end
			local function send(seq)
				local bytes = string.pack("<I2", seq) .. w.Rec("V", "Loose", string.char(seq))
				for _, slot in w.Sim._MockNet.Conns[w.Player].Listeners.V do
					slot.Fn(buffer.fromstring(bytes))
				end
			end
			send(1)
			send(2)
			send(2)
			w.Note("current", w.Rt.GroupKey.Epochs[epoch].RxV.Highest)
		end, MODES.Off)
	end)

	it("counts a single-record broadcast cut just before its id", function()
		both(function(w)
			w.Put("B", w.Rec("B", "One", "\1"))
			w.Put("B", "", nil, Harness.Const.Wire.SingleRecord)
			w.Note(w.Kept())
		end, MODES.Integrity)
	end)

	it("holds after its define is live, and on the lane, in the length and at the epoch it was sent for", function()
		local done = both(function(w)
			w.S.One.FireAll(1)
			w.S.Loose.FireAll(1)
			w.Sim.Step(3)
			w.Sim.ServerNet.Server.Grant(w.Player, "QuickClientExtra")
			w.Sim.Step(10)
			local ds = Harness.Internal.Runtime.Member(w.Rt, records[2].ByPath.F).Define
			-- Put LIVE three sequences ahead to simulate it overtaking the next
			-- datagrams.
			ds.LiveVSeq = w.Rt.GroupKey.Epochs[w.Rt.GroupKey.Current].RxV.Highest + 3
			ds.LiveEpoch = w.Rt.GroupKey.Current
			w.Parses = 0
			for v = 1, 5 do
				w.Put("V", w.Rec("V", "Loose", "\7") .. w.Rec("V", "F", string.char(v)))
			end
			w.Calls = w.Parses
			w.Note("mismatched")
			ds.Mismatch = true
			Armed.Bump(w.Rt)
			for v = 6, 7 do
				w.Put("V", w.Rec("V", "Loose", "\7") .. w.Rec("V", "F", string.char(v)))
			end
			ds.Mismatch, ds.Live = false, false
			Armed.Bump(w.Rt)
			for v = 8, 9 do
				w.Put("V", w.Rec("V", "Loose", "\7") .. w.Rec("V", "F", string.char(v)))
			end
			ds.Live = true
			w.Note("lengths")
			-- The first frame of each kind can enable direct reads for the second.
			for _ = 1, 2 do
				w.Put("B", w.Rec("B", "One", "\1") .. w.Rec("B", "One", "\2\3") .. w.Rec("B", "One", "\4"))
				w.Put("B", w.Rec("B", "One", "\1") .. w.Rec("B", "One", "\2", 1) .. w.Rec("B", "One", "\4"))
				w.Put("B", w.Rec("B", "One", "\1") .. w.Rec("B", "One", "\2" .. w.Rec("B", "One", "\5")))
				w.Put("B", w.Rec("B", "One", "\1") .. w.Rec("B", "Loose", "\2"))
				w.Put("V", w.Rec("V", "Loose", "\1") .. w.Rec("V", "One", "\2"))
				w.Put("U", w.Rec("U", "Loose", "\1") .. w.Rec("U", "One", "\2"))
				w.Put("R", w.Rec("R", "One", "\1") .. w.Rec("R", "Loose", "\2"))
				w.Put("B", w.Rec("B", "One", "\8"))
				w.Put("B", w.Rec("B", "One", "\9"), nil, 1)
				w.Put("V", w.Rec("V", "Loose", "\9"), nil, 1)
			end
		end, MODES.Integrity)
		-- The parser looks up F again until the define is live.
		expect(done.Calls).toBe(3)
		expect(table.find(done.Log, "F 4")).never.toBeNil()
		expect(table.find(done.Log, "F 3")).toBeNil()
	end)

	it("reads the next frame's values after a decoder raised while it passed over a twin", function()
		local codec = (records[1].ByPath.Both.Payload :: any).S2C
		local decode = codec.Decode
		codec.Decode = function(r, c, ...)
			if r.Skip then
				error("a decoder's mistake", 0)
			end
			return decode(r, c, ...)
		end
		table.insert(restore, 1, function()
			codec.Decode = decode
		end)
		local done = both(function(w)
			w.Put("R", w.Rec("R", "One", "\1"))
			local twin = w.Id("U", "Both") .. string.pack("<I4", 7) .. "\5"
			w.Put("U", twin)
			-- Skipping the duplicate makes the decoder throw. The next frame must still
			-- decode normally.
			w.Put("U", twin)
			w.Put("R", w.Rec("R", "One", "\7"))
			w.Note(w.Kept())
		end, MODES.Off)
		expect(table.find(done.Log, "Both 5")).never.toBeNil()
		expect(table.find(done.Log, "One 1 {1=7}")).never.toBeNil()
	end)

	it("opens no way over the session that a listener has replaced", function()
		local done = both(function(w)
			local first = true
			function w.Act(name)
				if name == "Loose" and first then
					first = false
					local session = Harness.Session(w.Sim, w.Player)
					Server.Rehello(Harness.Server(w.Sim), session, Harness.Const.Rehello.FlushError)
					local old = w.Rt.Client.RxU
					-- Finish the new handshake before the current frame finishes
					-- dispatching.
					w.Sim.Step(30)
					w.Note("again", w.Rt.Client.State, tostring(w.Rt.Client.RxU ~= old))
				end
			end
			w.Put("U", w.Rec("U", "Loose", "\1"))
			for _, slot in w.Sim._MockNet.Conns[w.Player].Listeners.U do
				local fn = slot.Fn
				slot.Fn = function(f, ...)
					fn(f, ...)
					-- Only the new session's replay window can recognise the duplicate.
					fn(f, ...)
				end
			end
			for v = 5, 7 do
				w.S.Loose.Fire(w.Player, v)
				w.Sim.Step(3)
			end
			w.Note(w.Kept())
		end, MODES.Off)
		expect(table.find(done.Log, "again Ready true")).never.toBeNil()
		expect(table.find(done.Log, "Loose 1 {1=7}")).never.toBeNil()
	end)

	it("is for codecs of ours: a game's own Read runs once, and what raises is the parser's to report", function()
		local codec = (records[1].ByPath.Ints.Payload :: any).S2C
		-- Leaf codecs check their own bounds before decoding. Use a codec without a
		-- specialised encode mode here.
		expect(codec._EncodeMode).toBeNil()
		local decode = codec.Decode
		codec.Decode = function(r, c, ...)
			if buffer.readu8(r.Buf, c) == 13 then
				error("a decoder's mistake", 0)
			end
			return decode(r, c, ...)
		end
		table.insert(restore, 1, function()
			codec.Decode = decode
		end)
		local done = both(function(w)
			for _, n in { 1, 2, 13, 3 } do
				w.S.One.FireAll(n)
				w.S.Own.FireAll(n)
				w.Sim.Step(3)
				w.S.One.FireAll(n)
				w.S.Ints.FireAll(table.create(n, 1))
				w.Sim.Step(3)
			end
			w.Reads = reads
		end, MODES.Off)
		expect(done.Reads).toBe(4 * 2) -- four reads on each of two clients
	end)
end)

describe("a listener that `receive` calls itself", function()
	it("keeps a run of replies intact when the listener adds an inbound hook", function()
		local bundle = Net.Define("HookDuringRun", {
			Ask = Net.ToClient(t.U16),
			Reply = Net.ToServer(t.U16),
		})
		local sim = track.Loopback(bundle, { Mode = "Off", Players = 1 })
		local p = sim.Players[1]
		local c = sim.As(p)
		local got = {}
		sim.Server.Reply.On(function(_, v)
			table.insert(got, v)
		end)
		c.Ask.On(function(v)
			c.Reply.Fire(v)
			if v == 1 then
				sim.ClientNet(p).Use({ Name = "first", Inbound = function() end })
			end
		end)
		sim.Step(30)
		c.Reply.Fire(0)
		sim.Step(4)
		local types = {}
		local slot = sim._MockNet.ServerHandlers.R[1]
		local send = slot.Fn
		slot.Fn = function(player, frame, ...)
			table.insert(types, buffer.readu8(frame, 1))
			return send(player, frame, ...)
		end
		for v = 1, 6 do
			sim.Server.Ask.Fire(p, v)
		end
		sim.Step(6)
		expect(got).toEqual({ 0, 1, 2, 3, 4, 5, 6 })
		expect(types).toEqual({ Harness.Const.Ctrl.Run })
	end)

	it("may add a hook, one for the next record only, or more records", function()
		local done = both(function(w)
			local function send(from: number)
				w.Put("R", w.Rec("R", "One", string.char(from)) .. w.Rec("R", "Solo", "\2") .. w.Rec("R", "One", "\3"))
			end
			w.C.Solo.Once(function(v)
				w.Note("solo", v)
			end)
			send(1)
			for from = 2, 4 do
				w.C.Solo.Once(function(v)
					w.Note("solo", v)
					send(9)
				end)
				send(from)
			end
			local first = true
			function w.Act()
				if first then
					first = false
					w.Sim.ClientNet(w.Player).Use({
						Name = "QuickClient",
						Inbound = function()
							w.Note("hook")
							return true
						end,
					})
				end
			end
			send(5)
		end, MODES.Off)
		expect(table.find(done.Log, "hook")).never.toBeNil()
	end)
end)

describe("random traffic", function()
	for name, options in MODES do
		it(`leaves the client as the parser and the runner would ({name})`, function()
			local frames, calls = 0, 0
			for seed = 1, 6 do
				local done = both(function(w)
					w.Clean = seed % 2 == 0
					play(w, seed, 150)
				end, options)
				for _, line in done.Log do
					frames += if string.sub(line, 1, 6) == "frame " then 1 else 0
				end
				calls += done.Calls[1]
			end
			expect({ frames > 600, calls < 0.8 * frames }).toEqual({ true, true })
		end)
	end
end)
